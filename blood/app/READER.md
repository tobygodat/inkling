# Reader handoff

The reader owns tags 200–251 and 260–280, the `reader.` keys and the shell's
existing `reader`, `loaded`, `content`, `read` and `place` slots while reading.
Keep the same TextKit view mounted across tab switches. The writer owns its
own editor. Open an item with `open_row` or dispatch.
  The phone skips hidden pages. Writes to the library index or highlights
  hold `lock_index`, which sync and imports take too.
  A place he reads doesn't: `put_place` stores it in `library/places.log`, which
  is mapped, and `settle_places` takes it into the index on a worker. Opening
  the library reads both. `compare/app/place-kill.sh` kills it part way.

- Opening an article asks its site for pictures it lacks (`arrivals.blood`).
  They wait in `library/arriving/<id>` until it is read again with them, in
  `reread_article`. Only an opening, or saving again, asks a site for anything.
- A paragraph that is only the link `markup.WATCH` opens a video, and so does
  the picture just above it (`LinkTarget.Video`, `inkling-video:`).

- Profile can call `reader_activity(root,260)` and
  `reader_open_passage(root,id,highlight)` after dismissing its navigation.
  The latter resolves the saved source passage after rendering. Source notes
  are read from the local catalog and stay separate from editable highlights.
- Selection actions pass an NSRange through `reader.selection` to tag 4.
  Ask snapshots absolute UTF-16 offsets for reading and Markdown byte
  offsets for writing. The worker verifies the rendered text and resolves
  `ask.passage` against the original source ranges, including chapter moves.
  The current chapter Markdown is in `content`.
- `Library` supplies registration, typesetting, edits and metadata changes.
  Keep `ReaderEvents` in Services. Worker jobs carry an identity ticket.
  TextKit offsets are UTF-16, persisted highlight offsets are Markdown bytes.
  Resolve moved chapters before matching. A paper change edits only colors.
- Run `compare/app/reader-compare.sh` from blood for the Swift comparison.
  On the disposable reader lane run `blood/compare/app/reader-mac.sh` for
  offscreen smoke tests or `blood/compare/app/reader.sh PhoneSnapshots/testChaptersAndFootnotes`
  from the repo root for the paired harness. Run MotionMetrics separately
  from PhoneSnapshots to stay inside the 720-second Xcode timeout.
  `blood/compare/app/reader-controls.sh` exercises iPhone controls and a
  selection without the Rust bridge. `reader-journeys.sh` runs the
  four bridge-free Swift journeys verbatim. Pass `long` followed by
  `ReaderJourneys/testReaderKeepsItsPlace` or `MotionMetrics/testPaperWash`
  for the public Pride fixture. Use demo fixtures only.

Highlight edits parse and verify their source on a worker, then repaint just
the marks. Profile needs its callers wired. The native sheet layout
and motion still differ. The Mac harness uses silent speech.
