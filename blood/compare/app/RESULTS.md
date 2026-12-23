# Shell comparison, December 23

Run compare/app/compare.sh from blood/. The driver uses the same Swift
PageStage release rule, TabRow and ScrollIntent as the reference checkout.
It also reads the demo manifest, Demo.swift and SharedPageServer's fixture.

| Test | Cases | Mismatches |
| --- | ---: | ---: |
| Drag and release | 10,000 | 0 |
| Dock centers | 10,000 | 0 |
| Scroll intent | 10,000 | 0 |
| Saved demo article records | 4 | 0 |
| Complete demo Markdown documents | 3 | 0 |
| Restore artwork after reopening with progress | 1 | 0 |

Hosted run 51217085078 passed blood check and all 238 workspace tests.
Lint exited successfully with advice outside app. The Linux release
app suite passed 11/11. Linux cross-built the unsigned Mac, Simulator and
device bundles. No Apple framework test execution is claimed on Linux.

The offscreen Mac harness checked settings round trips, text baselines,
compact and full window sizes, guarded numeric reads, and row 5,000 after
adding 10,000 records. The 1,000-cycle zombie run completed. The separate
leaks run exited nonzero with 6,112 bytes in 95 allocations. Its two roots
were an AppIntents autoShortcut XPC cycle (94 allocations) and ImageIO's
IIOGetCodesigningIdentifier (one allocation). This is an outstanding
leak report, with no suppression applied.

Hosted run 51213914022 passed the standalone Light and Dark phone capture.
An earlier paired run timed out in Swift before the Blood tests. These
results alone do not establish that any unchanged journey passes.

## Native-resolution Inbox pairs

Swift is on the left and Blood on the right. Reference from run 51218590902,
Blood from 51223485184 at 51771f6, iPhone 17 Pro on iOS 26.5 and macOS 26.
These are unscaled side-by-side PNGs converted to sRGB by pixels.py.
All four were inspected. Counts cover the whole image including chrome
and the read-only article preview.

| Pair | RGB pixels differing |
| --- | ---: |
| [Mac Light](images/mac-light.png) | 256,200 / 1,024,000 |
| [Mac Dark](images/mac-dark.png) | 253,480 / 1,024,000 |
| [iPhone Light](images/iphone-light.png) | 244,006 / 3,162,132 |
| [iPhone Dark](images/iphone-dark.png) | 204,521 / 3,162,132 |

The phone shows larger site artwork, a different Profile symbol, different
text weights and spacings, a final row separator and a different Ask
circle. At the largest text setting the metadata can truncate. On the Mac,
the titlebar, search, sidebar selection and filter controls still differ.
The reader preview shows alt text for the painting. Text leading, wrapping
and the transition to the Ask pill differ. There is no visual parity claim.

Run 51223485184 passed all 238 workspace tests, FoundationJourney and
ShellPictures. This includes the interrupted page transition, the five-slot
dock with the default Appearance pin, a Library round trip and accessibility
type checks. The tests used no live credentials or personal data.

## Unchanged journeys

Hosted run 51228795966, code 140bb79, passed three of four unchanged
methods. All twelve exported screenshots were inspected.

| Journey | Result |
| --- | --- |
| testSlideAlongAndNarrowTheInbox | Passed, including both directions of the rolling Ask tap and the larger text launch |
| testOneLineForTabsReadingAndAsk | Passed, including the pixel checks for folding, progress, Ask and the draft |
| testAMissingIconComesByItself | Passed with a loopback server and Swift reopening the saved Blood library |
| testSwipeAPageBackAndTurnItRound | Failed only at PageJourneys.swift line 113 waiting for the full writer's editor |

The last method passed partial and full swipes, interrupted navigation,
restored reading position across launches and both native Profile/Sources
pops before it opened the draft. The editor keyboard, word selection and
Ask suggestion strip beyond that point have no shell implementation.
The failed assertion remains unchanged. Pass the selected
`PhoneSnapshots/test…` arguments to compare/app/runner.sh for a
journey-only run without rebuilding Swift screenshots.

## Lists, Profile, account and sharing

These checks used isolated demo directories and fake credentials. No live
account, production Keychain, provisioning profile or physical device was
used. The Swift journeys were unchanged.

- [51239866243](https://github.com/tobygodat/apple-cloud/actions/runs/51239866243)
  passed all 269 workspace tests at 9248c9a. This includes the extension's
  NSDataDetector cases with a bare domain, an email, embedded credentials
  and ambiguous links.
- [51241810198](https://github.com/tobygodat/apple-cloud/actions/runs/51241810198)
  passed all 272 workspace tests at a594a8a. The subsequent app harness
  exited 39 because the demo newsletter URL lacked the Worker’s
  `/newsletters/` path. The harness now stages all four MacSnapshots URLs.
- [51242387346](https://github.com/tobygodat/apple-cloud/actions/runs/51242387346)
  passed the corrected Mac harness at bf70a0b, including provider isolation,
  density persistence, archiving and restoring, sign-in, four durable
  receipts, the second sync to settle them, Inbox filters, three follows,
  one unfollow, Readwise connect/disconnect and sign-out. All 32 exported
  PNGs were inspected. The fast run had demo articles and no fixture books.
- On Linux at 659de0a, `compare/app/compare.sh` reproduced the six rows
  above with zero mismatches. The Linux development linker refused 18
  workspace tests at a594a8a (Apple frameworks and host TLS). The remaining
  254 passed. The release app, sources and sync suites passed 17/17,
  42/42 and 26/26 respectively.

### Earlier phone runs

[51237660191](https://github.com/tobygodat/apple-cloud/actions/runs/51237660191)
passed Library filters and archiving. Three other tests stopped at the
heading or the 38-point Profile target. The five source journeys in
[51238268692](https://github.com/tobygodat/apple-cloud/actions/runs/51238268692)
stopped at that same target. A custom leading group now holds the title
and the 44-point Profile button.

[51239396336](https://github.com/tobygodat/apple-cloud/actions/runs/51239396336)
at 16f01cf passed FoundationJourney, ShellPictures, the tab-line journey
and Inbox narrowing. PageJourneys reached the editor assertion on line 113.
The icon recovery journey could not find Add because UIKit had collapsed
it and Search into More. The header now groups the trailing actions.
All 40 exported PNGs were inspected, including the four native-size pairs.
These full-frame counts include the preview reader.

| Inbox at 16f01cf | RGB pixels differing |
| --- | ---: |
| Mac Light | 257,469 / 1,024,000 |
| Mac Dark | 256,611 / 1,024,000 |
| iPhone Light | 291,187 / 3,162,132 |
| iPhone Dark | 195,431 / 3,162,132 |

The captures showed higher row text and a wider Mac selection than Swift.
The Mac controls, row insets and baselines and the phone metadata and
separators were adjusted after these captures. The Mac reader was missing
the painting and had different wrapping. The largest phone size displayed
both metadata lines, with a truncated second title.
