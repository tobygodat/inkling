# Shell handoff, December 23

Use app/README.md for the screen pattern, services and proof commands.
See compare/app/RESULTS.md for measured differences. Build with Blood 0.0.19.
The Swift checkout is the reference. The final dock slot defaults to
Appearance, restored from Navigator's preference keys. Profile is in the
navigation bar. Do not change the Swift journeys to accept the port.

## What other screens can build on

- One root dictionary owns each window's UI state. The registry mounts
  views once and dispatches by tag. Keep site data and item titles out of
  dictionary keys. Row controls refer to the current catalog index. Catalog
  reloads resolve each tab's selection by ID. A separate index handles
  narrowing and search. Both platforms use a visible row pool.
- Keep the UIKit navigation controller for Profile and Sources. List to
  page transitions use the root's pan and display link. The title, progress
  and list share one position. Route new horizontal controls through the
  recognizer delegate before handling page turns.
- Library loads the current chapter. Documents reads and writes Markdown.
  Settings edits settings.json without dropping fields. Ask uses a worker
  and request-local sink. Sync remains Offline. Connect the sync service
  in services.blood when its implementation is available. The live
  Keychain, real data and paid providers were deliberately never tested.
- Only the isolated runner may upload a work branch. From the repository
  root use `blood/ci/mac-run.sh app 'blood/compare/app/runner.sh'` if
  authorized. This builds both references without any old Mac paths or
  cached bindings. Only publish demo data. Mac stress is a separate run
  with `books/fetch-fixtures.sh && cd blood && app/snap.sh mac stress`.

## Remaining work

- The reader is a read-only one-chapter preview. Article text comes from
  markup.render_book. The full reader owns styled runs, byline and photo
  attachments on iPhone, images in the Mac prose, playback, highlights,
  chapter navigation and rich gestures. Playback and highlights toolbar
  controls are disabled until those actions exist.
- Writing opens a read-only document preview. PageJourneys.swift enters
  the editor at scrollARowUnderTheSwipe. That portion needs editing,
  keyboard Done, text selection, Ask suggestions and the horizontal
  wordings row. Do not alias a preview as an editor.
- Profile and Sources provide native navigation and section rows. Only
  Sources and Appearance open from Profile. Pinned screens other than
  Appearance still need their own views. Full settings, pin editing,
  provider configuration and source imports belong to those screens.
  Ask shows a composer and response. Conversation history, citations
  and suggestion rows are still outstanding.
- Filter scrubbing follows the nearest word. It does not interpolate
  adjacent lists continuously. The native title, control groups, row
  spacing, line motion, glass and typography still need visual work.
  The AppKit screenshot includes a real window kept off screen.

## Final phone run

On 140bb79 the four unchanged journeys reached all the shell assertions.
Inbox narrowing, the tab line and missing artwork passed end to end.
The page journey failed only on PageJourneys.swift line 113, waiting for
the writer editor. Continue there when the writer and Ask controls exist.
Keep app job completion named ink_job_complete. The NSURLSession delegate
already exports ink_complete, which takes five arguments. A duplicate
export stalled saves despite passing source checks.
