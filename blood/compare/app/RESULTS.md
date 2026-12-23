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
