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
