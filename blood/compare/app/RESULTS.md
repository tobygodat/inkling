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

### Source, sync and share journeys

[51240651574](https://github.com/tobygodat/apple-cloud/actions/runs/51240651574)
at 0163491 ran 11 unchanged phone methods. Four passed, three reached an
unimplemented surface, and four failed in the shell. The Mac proof in
this run still had the newsletter fixture error. I inspected all 46
exported PNGs and the recordings of the pin and share failures.

| Phone method | Observed result in this run |
| --- | --- |
| testFollowAndFileInLibrary | Passed, including both appearances and unfollow |
| testLibraryFiltersAndArchive | Passed in both appearances |
| testOtherSourcesShareAnArticle | Passed |
| testReadwiseResumesAnInterruptedImport | Passed, including an app restart and retrying a missing item |
| testImportReaderBooksAndFiles | Imported EPUB and PDF, verified positions and filters, opened reader. Stopped at line 2019 on `toggle-finished-from-reader` |
| testReadwiseBackfillAndRefresh | Recovered from an invalid token, imported, searched tags, configured the source and opened a passage. Stopped at line 1809 on the second reader jump |
| testSignInSyncInboxFeedsAndReadwise | Signed in, cancelled sign-out, connected Readwise, followed and removed feeds, checked all three Inbox channels and received a document. Stopped at line 822 on `new-document` |
| testEveryScreenInLightAndDark | Line 51, Search hidden in More |
| testProfileFromEveryTab | Line 1577, three accessible copies of Inbox |
| testPinShortcutToTabBar | Line 1621, drag from Highlights to Library |
| testReceiveSharedArticle | Line 1005, Save extended below the safe area |

### Mac comparisons and follow-up

[51242919196](https://github.com/tobygodat/apple-cloud/actions/runs/51242919196)
at 659de0a passed the paired Mac methods. I inspected 25 Swift and 34
Blood PNGs. The 1,280 × 800 Inbox frames differed at 248,258 pixels in
Light and 248,985 in Dark. The feed fixture had different metadata and
no selected article. Settings had an extra persistent appearance control,
and Archive and Highlights were embedded in the settings panel.

[51246395681](https://github.com/tobygodat/apple-cloud/actions/runs/51246395681)
at 66a4d22 passed check, lint, all 272 workspace tests and the account
harness. I compared all 32 Blood PNGs against the preceding references
where available. The feed selection, byline and metadata now agreed.
The demo still had seven Inbox rows where Swift's separate account
fixture had four. This fast run lacked the three fixture books. Settings
showed the new Account, Profile, Reading and Feeds layouts and the Save
Link footer. The Archive and Highlights windows changed after this run.

### Mac at 143aef9

[51247171079](https://github.com/tobygodat/apple-cloud/actions/runs/51247171079)
passed `blood check`, `blood lint` with advice and 272/272 workspace tests.
Swift's two MacSnapshots methods and the Blood offscreen harness passed.
All 59 PNGs were inspected, including the separate Archive and Highlights
windows, toolbar, settings, account, feeds and the Save Link sheet.

The first column of counts isolates the sidebar and list, the leftmost
578 × 800 pixels of each native-resolution sRGB image. The second
includes the entire 1,280 × 800 frame. The reader shows the text preview
in Blood. Swift shows the painting in Inbox and a loading spinner in
both Library captures. The Swift comfortable capture caught a fade.

| Mac screen | Sidebar and list differing / 462,400 | Full frame differing / 1,024,000 |
| --- | ---: | ---: |
| [Inbox Light](images/lists/mac-light.png) | 34,364 | 248,302 |
| [Inbox Dark](images/lists/mac-dark.png) | 39,669 | 248,972 |
| Feeds Light | 33,745 | 186,462 |
| Feeds Dark | 39,021 | 183,177 |
| Library Light | 32,705 | 115,593 |
| Library Dark | 50,583 | 161,550 |
| Comfortable Light | 46,465 | 261,737 |

The row artwork, bylines, filter labels and selections are close. Title
bar tint, traffic lights, row baselines, separators, progress marks and
search focus differ. The settings backgrounds, controls and weights
differ visibly. Reading Settings differed at 266,812 / 277,200 pixels in
Light and 274,531 in Dark. Save Link differed at 9,412 / 92,000 and
25,381 / 92,000. The Archive has a permanent Bring Back action. Some
panels use different heights. There is no pixel parity claim.

At the same revision Linux passed check, lint, the 85 release tests,
the 30,008 comparisons and all three unsigned builds. The Linux
development workspace run passed 254 with 18 linker refusals as before.
Both iOS bundles and their embedded extension declare the same app group
as the generated entitlements. Signing and provisioning were outside
this run.

### iPhone at feeb15e

[51245804396](https://github.com/tobygodat/apple-cloud/actions/runs/51245804396)
ran ten tests and passed six. All 26 PNGs were inspected. FoundationJourney,
ShellPictures, testOneLineForTabsReadingAndAsk, testSlideAlongAndNarrowTheInbox,
testAMissingIconComesByItself and testPinShortcutToTabBar passed. That includes
the Highlights drag, unpin, Activity, tab preview and persistence after relaunch.

- testEveryScreenInLightAndDark reached reader chrome at line 66.
- testSwipeAPageBackAndTurnItRound reached the editor at PageJourneys line 113.
- testProfileFromEveryTab still counted two copies of Inbox at line 1577.
- testReceiveSharedArticle passed the safe area and Save assertions, then
  missed Retry in the foreground app at line 1014.

The phone Inbox differed from the Swift reference in run 51239396336
at 207,259 / 3,162,132 RGB pixels in Light and 167,672 in Dark.
The Profile symbol, title, word spacing, trailing controls, progress marks,
rule contrast, dock symbols and Ask circle still differed. The row pitch
and site artwork were much closer than the first shell capture.

[51246652354](https://github.com/tobygodat/apple-cloud/actions/runs/51246652354)
did not reach tests. The phone-only comparison skipped the Mac script
that generated the reference Xcode project. The runner now invokes
XcodeGen for the phone reference directly.

### Paired phone settings and sharing at a08d399

[51249740466](https://github.com/tobygodat/apple-cloud/actions/runs/51249740466)
reached the six-minute timeout building Swift and produced no images.
The next run compiled only the arm64 reference app. The Proof target
provides its tests.

[51251752011](https://github.com/tobygodat/apple-cloud/actions/runs/51251752011)
passed ShellPictures and SettingsPictures on both apps. All 50 PNGs
were inspected, including 20 pairs and 10 additional journey images.
Three of five Blood methods passed, including pin editing. The share
journey now queued the link, displayed HTTP 503 and Details, preserved
the queue across restart, retried, downloaded the article and opened
the reader. It stopped at line 1046 on the reader archive action.
The later share-as-text and Library actions were beyond this stop.
The share package test exercises the system detector on a bare domain.

Profile still counted two titles at line 1577. The accessibility dump
identified the second as a 1 × 1.3 pt UIKit navigation title at the
center of the bar. The following revision names the bar directly.
The unchanged main every-screen journey was not used to skip over
the reader. These separate settings captures start from a fresh demo
in each appearance. They do not create a reader highlight.

Each column counts differing native sRGB pixels out of 3,162,132.
Swift appears on the left in the linked pairs.

| iPhone screen | Light | Dark |
| --- | ---: | ---: |
| Inbox | [207,259](images/lists/iphone-light.png) | [167,672](images/lists/iphone-dark.png) |
| Library | 259,167 | 219,536 |
| Profile | 295,898 | 177,678 |
| Customize Tab Bar | 600,124 | 545,899 |
| Sources | 224,292 | 185,497 |
| AI Provider | 433,917 | 395,064 |
| Archive | 208,116 | 169,288 |
| Highlights | 130,418 | 90,948 |
| Appearance | 759,270 | 750,318 |
| Comfortable Inbox | 279,386 | 239,736 |

The Profile activity summary, photo and pin indicator, title size,
Library filter spacing, appearance control geometry, search and empty
states differed. Swift reports 19 pt and line height 1.65 for the
default iPhone Look. This capture showed 21 pt and 175%. Later changes
address the typography, Profile summary, search and settings controls.

### Merged editor at cc4e882

Merged 6be60e0. [51255808457](https://github.com/tobygodat/apple-cloud/actions/runs/51255808457)
passed check, lint with advice and all 277 workspace tests. The separate
offscreen account proof exercised the Ask missing-key action, fake key
save, provider switch and removal, and an incoming sync during uncommitted
TextKit input. It verified the file stayed at its old base until the
checkpoint and both edited bodies survived the next sync. The portable
regression also checks that a subsequent remote revision reaches a clean
open editor. Holding every open draft failed that last assertion.

The quick Mac writer harness used Walking and passed 4,812 disk comparisons
across 4,000 edits and review actions. Native TextKit ran 128 comparisons
including 27 marked compositions. Both reported zero mismatches. The 50
typing samples had a 14,562 µs median and 29,562 µs maximum. I inspected
all 46 PNGs, pairing them with the Swift Mac captures from 51247171079
where available. This run omitted the fixture books. The settings weights,
spacing and archive controls differ, and the reader is still a preview.

### Phone after merging the writer at 86d7787

[51256522130](https://github.com/tobygodat/apple-cloud/actions/runs/51256522130)
passed seven of nine methods. All 47 PNGs were inspected. The bar now
has one heading. testProfileFromEveryTab passed on Inbox, Library,
Writing and Appearance. testSignInSyncInboxFeedsAndReadwise passed,
including entering a new draft on iPhone and checking its text on the
fake server. testAMissingIconComesByItself, testSlideAlongAndNarrowTheInbox,
testOneLineForTabsReadingAndAsk, SettingsPictures and ShellPictures passed.

The two failures were in gestures.

- testPinShortcutToTabBar stopped at PhoneSnapshots line 1621. The drag
  from pinned Highlights to Library left Highlights selected. This had
  passed in both 51245804396 and 51251752011. The failure left a sixth
  tab visible in the subsequent captures.
- testSwipeAPageBackAndTurnItRound advanced through the reader, editor,
  keyboard, Ask and the horizontal list of wordings. The last rightward
  drag at the start of the wordings did not return to the drafts list
  at PageJourneys line 139. This is inside writer review.

The following measurements compare the preceding run's Swift UI to this
Blood run. The extra Marks shortcut affects both appearances, including
the condensed dock and the pin indicator on Profile. The default reading
size and spacing now agree. Appearance, Provider, Archive and Highlights
still show differences in spacing, controls or styling.

| Differing / 3,162,132 | Light | Dark |
| --- | ---: | ---: |
| Inbox | 217,802 | 178,303 |
| Library | 272,601 | 233,048 |
| Profile | 313,773 | 193,401 |
| Customize Tab Bar | 582,122 | 527,211 |
| Sources | 232,718 | 194,001 |
| AI Provider | 375,924 | 357,042 |
| Archive | 204,524 | 165,796 |
| Highlights | 130,046 | 90,608 |
| Appearance | 457,392 | 448,575 |
| Comfortable Inbox | 289,929 | 250,367 |

### Writer protection and Linux checks at 271aedd

The sync test now follows the editor conflict with a later remote deletion.
Opening a pinned shortcut left the tab index on Writing while clearing the
visible page. The old condition allowed the remote deletion, failing the
file-exists assertion. The saved Writing page now protects the draft until
it is closed. Tab switching runs the same save guard on a press, a horizontal
drag and a pinned shortcut.

Linux passed `blood check` and `blood lint` with 13 advisories. Release
tests passed 22/22 in app, 42/42 in sources and 26/26 in sync. Workspace
`blood test` reported 259 passed, zero failed and 18 linker refusals
(1 host, 3 importing_tests, 7 native, 6 pdftext and 1 share).
These require Apple frameworks or hit the Blood Linux TLS linker issue.

Shell comparisons had zero mismatches across 10,000 page gestures, 10,000
dock centers, 10,000 scroll steps, four article records and three drafts.
The artwork restore also passed. Writer replay had zero mismatches in 4,812
disk comparisons. All three unsigned builds succeeded. Both iPhone app
and extension plists agreed with the generated App Group entitlement, and
both Simulator executables contained the rendered entitlement.

### Pin rerun and restored phone defaults at 0c3cf1c

[51260398134](https://github.com/tobygodat/apple-cloud/actions/runs/51260398134)
passed all three methods. testPinShortcutToTabBar completed both horizontal
drags, unpinning, Activity, preview gestures, labels, haptics, three pins,
relaunch and restoration. Keeping button tracking alive during the pan
allows the outside release to complete a switch. This was one successful
rerun after an intermittent failure. ShellPictures and SettingsPictures
both passed. I inspected the three pin captures and all 20 pairs with the
unmodified Swift reference from 51251752011. The Writing checkpoint change
at 271aedd came after this Simulator build.

| Differing / 3,162,132 | Light | Dark |
| --- | ---: | ---: |
| Inbox | 207,259 | 167,672 |
| Library | 259,167 | 219,536 |
| Profile | 298,477 | 179,572 |
| Customize Tab Bar | 591,289 | 537,291 |
| Sources | 219,284 | 180,489 |
| AI Provider | 362,490 | 343,530 |
| Archive | 191,090 | 152,284 |
| Highlights | 116,612 | 77,096 |
| Appearance | [443,958](images/lists/iphone-appearance-light.png) | [435,063](images/lists/iphone-appearance-dark.png) |
| Comfortable Inbox | 279,386 | 239,736 |

Inbox row pitch, site artwork and the dock are close. Title and control
weights, separators, progress symbols and Library filter spacing still
differ. The Profile and Sources rows are taller. Customize Tab Bar uses
a navigation screen with a compact preview and different shortcut order.
Swift presents a sheet. Provider has explicit save buttons. Archive has
a persistent Bring Back button and lacks the usual site artwork and
metadata. The Automatic paper sample, stepper and settings spacing differ.
These are visual differences on both backgrounds.

Across runs seven of the eleven requested phone methods passed end to
end. Four stopped inside the reader at the lines recorded above. Three
of the four shell methods passed end to end. The fourth reached the
last writer review swipe in 51256522130. No Swift journey was modified.

### Final macOS workspace verification

[51263258687](https://github.com/tobygodat/apple-cloud/actions/runs/51263258687)
at e0680c6 included the pinned-draft removal regression. Check passed,
lint completed with 13 advisories, and the workspace reported
`picked=277 executed=277 passed=277 failed=0 skipped=0 refused=0`.
This was a workspace test run. It did not recapture screens.

### Link saves, repair and queue follow-up

[51265508287](https://github.com/tobygodat/apple-cloud/actions/runs/51265508287)
at 683ac93 compared Swift's ArticlePage.load directly with the Blood
loader on a disposable hosted Mac. Each made 20 requests to the same
loopback server, in the same order with the same user agent. All 19
outputs matched byte for byte, including the resolved URL or error.

| Case | Compared | Mismatches |
| --- | ---: | ---: |
| UTF-8, Windows-1252, ISO Latin-1, Shift JIS, EUC-KR, GB2312, GBK | 7 | 0 |
| Wrong, unknown or invalid encoding | 3 | 0 |
| Short URL and redirect destination | 2 | 0 |
| HTTP 503 and PDF | 2 | 0 |
| Over 6 MiB in preview, over 16 MiB on save, exactly 25 MiB, over 25 MiB declared and streamed | 5 | 0 |

The release app tests now exercise the following mutations. Each change
was made independently, run against the tests and removed. All four
caused a failing assertion.

| Temporary change | Failure |
| --- | --- |
| Advance a bookmark watermark after skipping an item | Reopened Raindrop source had a nonempty `since` |
| Send the open book's progress | Fake Readwise recorded an extra outbound update |
| Leave a saved share in the queue | Too many receipts after saving the short and direct links |
| Remove a failed share | Missing receipt after HTTP 503 |

The queue test also covers interruption between links, a new arrival
during a pass, duplicate destinations and an unreadable library index.
A separate offline test checks the repair attempt marker and preserves
archive status and reading position. Archive ordering failed first with
the previous library order, then passed with the most recently archived
items first and original order for ties.

Linux passed `blood check` and `blood lint` (13 advisories after
81664fc). Release tests passed 26/26 app, 42/42 sources and 26/26 sync.
All three unsigned builds succeeded at fd751c8. The two iPhone bundles
contain the extension. The portable Swift comparison at 81664fc reported
zero mismatches across 10,000 drags, 10,000 dock centers, 10,000 scroll
steps, four article records and three drafts. The artwork test passed
with the original page pointing to a missing image and only the new
page supplying a usable icon URL.

### Ten consecutive pin journeys

[51264302302](https://github.com/tobygodat/apple-cloud/actions/runs/51264302302)
at 608717f ran the unchanged `testPinShortcutToTabBar` ten times in
one xcodebuild invocation with `INKLING_TEST_ITERATIONS=10`. All ten
passed in 972.858 seconds, with zero failures or retries. I inspected
all 30 exported screenshots of pinned Highlights, icons-only Profile
and the six-tab preview. They exercise the live dock, sheet, relaunch
and restored switches. They are Blood captures without a corresponding
Swift run for these three states.

The earlier failure occurred during the first drag from Highlights to
Library. The dock now keeps button tracking through the pan and can
finish an outside release. When UIKit reports zero touches at lift,
the pan commits the last tracked slot instead of selecting again
from an empty touch centroid. The original failing run lacked gesture
coordinates, so its exact cause remains unconfirmed.

### Paired settings and lists before the reader merge

[51265906302](https://github.com/tobygodat/apple-cloud/actions/runs/51265906302)
at 07e7ff1 passed the Swift reference methods (2/2) and Blood methods
(5/5), including unchanged missing artwork, Library filters and Archive,
and Profile from every tab. I inspected all 52 captures, including 20
paired screens and 12 additional journey images. Library filters now
pack left. The provider name, artwork, completion mark, split Auto
sample and actual tab preview appear in Light and Dark. The preview
sat too high in the sheet. Book rows were short and Archive began too
low. Those offsets were adjusted after this run.

| Differing RGB pixels / 3,162,132 | Light | Dark |
| --- | ---: | ---: |
| Inbox | 208,488 | 168,896 |
| Library | 252,416 | 212,774 |
| Profile | 289,968 | 168,292 |
| Customize Tab Bar | 361,878 | 474,307 |
| Sources | 198,331 | 159,537 |
| AI Provider | 203,453 | 182,303 |
| Archive | 151,159 | 112,340 |
| Highlights | 118,610 | 79,095 |
| Appearance | 282,966 | 290,567 |
| Comfortable Inbox | 273,271 | 233,616 |

[51266550239](https://github.com/tobygodat/apple-cloud/actions/runs/51266550239)
at 81664fc passed 281/281 workspace tests, the 19 loader comparisons,
Swift's two Mac methods and the Blood settings, account and list harness.
I inspected 59 PNGs, including 23 pairs. The new `--mac-lists` comparison
reported 33,501 Light and 38,675 Dark differing pixels in the 578 × 800
Inbox columns. The 660 × 420 Reading panel differed by 24,318 and 35,250
pixels respectively. All paired window sizes agreed. Account and Feeds
still had different insets, title weights and field backgrounds. The
rendered pages on the right were still the old preview.

### Reader integration

Merged c2ffbf4 at 40e442a. The reader uses the shared loader for web
previews. Manual restoration uses the saved HTML and the original item
ID. The new test failed when the code repeated the normal Save Link path,
then passed with an offline original, preserved archive status, reading
position and added date. A missing original falls back to the site and
reports HTTP 503 in the failure fixture. Inbox and Library now expose
`list-search` and `close-search` after the shared field is laid out.

After merging the reader, Linux check and lint succeeded (13 advisories).
Release tests passed 29/29 in app, 42/42 in sources and 26/26 in sync.
The Swift/Blood shell comparison had zero mismatches in 30,008 cases.
I rebuilt all three unsigned targets and repeated the app tests at
ffb0024. The simulator and device bundles both include the extension.

[51271014898](https://github.com/tobygodat/apple-cloud/actions/runs/51271014898)
at f192099 passed 284/284 workspace tests, all 19 Swift/Blood loader
comparisons, both Swift Mac methods and the Blood Mac proof. That proof
includes an incoming draft edit between typing and the editor checkpoint.
I inspected all 59 PNGs, including 23 pairs. Account and Feeds positions
are closer, with 28,942 and 36,734 differing pixels in Light. The right
pane now renders the native reader. The Swift Library reference caught
a loading spinner, so its full-window numbers include that transient
state. The writer reset the shared search prompt after list layout.
I moved the Mac prompt update after that step and adjusted settings
controls and sidebar baselines for a second comparison.

### Phone after the reader merge

[51271118496](https://github.com/tobygodat/apple-cloud/actions/runs/51271118496)
at f192099 passed 10/11 unchanged methods. Sign-in, sync, feeds and
Readwise, Profile from every tab, pin editing, interrupted import,
following and filing, sharing from other sources and Library filters
and Archive passed. So did the missing-icon, reading-line and reversible
swipe methods. All 40 images were inspected. The remaining method got
through filter scrubbing, unread and site selection and chip removal,
then failed ListJourneys.swift:64. A 14-point rolling tap on Ask did
not leave the panel open. Keeping the button alive during a dock pan
made it possible to open the composer on the pan and then immediately
toggle it off on touch-up. At c4fb575 both paths call the same phone
open action and only the first call collects the selection.

[51270789497](https://github.com/tobygodat/apple-cloud/actions/runs/51270789497)
at c794c66 passed 4/8 methods. Readwise backfill and refresh, tab return
without flitter, ShellPictures and SettingsPictures passed. Search
accepted typing, returned with Walking still filtered, and cleared on
close. I inspected 86 images, including 20 against the Swift captures
from 51265906302. A spare magnifier was visible beside All until search
opened. At 02e5821 the text field owns that view from the start.

These are the four failures in the unchanged PhoneSnapshots.swift file.

| Method | Last verified | Stop |
| --- | --- | --- |
| testEveryScreenInLightAndDark | List, Profile, Customize, Archive, Appearance and Highlights in both tones | 227, the reader's Match tabs to reading paper switch was not hittable |
| testImportReaderBooksAndFiles | Imported the book and files, opened Walden and marked it finished | 2024, reader archive label did not change to Bring back to Library |
| testReadSourceNotesAndPreview | Long press restored the picture and icon under the original ID and added date. Offline retry, following a preview link and returning from the browser worked | 1188, Back after opening the external site did not restore the Tide preview title |
| testReceiveSharedArticle | Extension, offline queue, Details with Copy link, retry and opening the downloaded article worked | 1049, reader archive label did not change to Bring back to Inbox |

Both archive assertions expect the destination. The reader uses the
shorter “Bring back” label. Those assertions leave the later persistence
and finish checks unverified. Reader controls and navigation belong to
the reader implementation. The Swift methods were not changed.

### Mac after the search and settings adjustments

[51273127895](https://github.com/tobygodat/apple-cloud/actions/runs/51273127895)
at ffb0024 passed 284/284 workspace tests, the two Swift Mac methods and
the Blood settings, account and list proof. I inspected all 59 PNGs,
including 23 native-size Swift/Blood pairs. The table shows pairs of list
columns without the reader and entire frames for the independent panels.
The links open examples with Swift on the left.

| Screen | Pixels | Differing Light | Differing Dark |
| --- | ---: | ---: | ---: |
| Inbox | 462,400 | 33,236 | 38,412 |
| Feeds in Inbox | 462,400 | 32,838 | 38,013 |
| Library | 462,400 | 32,604 | 50,532 |
| Comfortable Inbox | 462,400 | 45,664 | — |
| [Reading](images/lists/mac-settings-ffb0024.png) | 277,200 | 24,311 | 35,243 |
| Profile | 303,600 | 24,308 | 24,578 |
| [Account](images/lists/mac-settings-account-ffb0024.png) | 298,320 | 29,280 | 29,858 |
| [Archive](images/lists/mac-settings-archive-ffb0024.png) | 289,280 | 19,585 | 19,370 |
| [Feeds](images/lists/mac-settings-feeds-ffb0024.png) | 290,400 | 36,796 | 37,436 |
| Highlights | 276,480 | 32,863 | 33,056 |
| Sign in | 298,320 | 22,769 | 23,043 |
| Save Link | 92,000 | 9,412 | 25,381 |

The Inbox window including the reader differed at 241,291/1,024,000
pixels in Light and 245,532 in Dark. The Swift Dark Feeds and Library
reader captures still showed loading states. The correct search prompt
is now visible and Highlights has the filled field. Mac text appears
heavier, the title bar buttons sit higher, the selected sidebar fill
differs and the field focus, stepper, swatch and segment edges differ.
Archive has an extra final separator. Swift captured the window server
and Blood cached AppKit views without ordering a window onscreen.

### Repeated dock verification

[51276318752](https://github.com/tobygodat/apple-cloud/actions/runs/51276318752)
at 5752937 passed six unchanged executions in 497.397 seconds.
testSlideAlongAndNarrowTheInbox passed 3/3, covering the two directions
of rolling taps on Ask and returning to the same article each time.
testPinShortcutToTabBar passed 3/3, in addition to the earlier ten
consecutive passes. I inspected the 27 captures. These still show the
extra search accessory that was removed in the next commit.

### Final paired phone verification

[51276447093](https://github.com/tobygodat/apple-cloud/actions/runs/51276447093)
at 02e5821 passed Swift 2/2 and Blood 3/3. I inspected all 41 images,
including the extra search-return capture. The magnifier is gone from
the filter strip. Search accepts typing, keeps the query across the
reader and two other tabs, and closes back to the full list. The pairs
below are the original 1,206 × 2,622 captures side by side, Swift first.
Each count compares one full frame without alignment or resizing.

| Differing RGB pixels / 3,162,132 | Light | Dark |
| --- | ---: | ---: |
| Inbox | 208,488 | 168,896 |
| [Library](images/lists/iphone-library-02e5821.png) | 214,397 | 174,785 |
| Profile | 283,661 | 161,858 |
| [Customize Tab Bar](images/lists/iphone-customize-tab-bar-02e5821.png) | 162,759 | 394,286 |
| Sources | 198,331 | 159,537 |
| [AI Provider](images/lists/iphone-provider-02e5821.png) | 132,794 | 120,036 |
| [Archive](images/lists/iphone-archive-02e5821.png) | 118,627 | 80,130 |
| Highlights | 118,610 | 79,095 |
| Appearance | 281,600 | 289,201 |
| Comfortable Inbox | 273,271 | 233,616 |

The preview, Library filters, provider fields and Archive row now have
the Swift structure. Remaining differences include list and settings
baselines, title and symbol weights, the Profile badge, row rules, dark
sheet and back-button tint, switch and menu styling, and Comfortable
excerpt wrapping. The first dark Customize image also differs in the
area behind the top of the sheet. There are no pixel-identical pairs.

Across the merged runs, 8/11 original phone methods passed end to end,
as did all four shell methods and the additional tab-return method.
The additional restoration method got through the original-image checks.
The four remaining reader stops are listed above. I did not exercise a
real account, OAuth provider, paid API, production Keychain, a signed
App Group or physical hardware. The share journey ran with a local
fixture and an isolated Simulator group. No Swift journeys changed.

Linux check, lint (13 advisories), app release tests (29/29), the 30,008
shell comparisons (zero mismatches) and all three unsigned builds were
repeated at 02e5821. The final Mac workspace and screenshot run preceded
the last two phone-specific changes. There was no server, host service,
sync protocol or on-disk schema change. The app and extension must have
matching App Group entitlements when provisioned. A link detected in
text without a scheme uses HTTPS. Explicit HTTP remains HTTP.

## Import settings, list spacing and settings controls after 89e4ced

### Import checkpoints

The fixture test for an interrupted Readwise import now changes the Share
default and the connection’s destination, automatic updates and progress
sharing while an older catalog is held by the worker. It failed first at
the next reload (54/55 passed). A second check for a repaired document
after the next checkpoint failed with 55/56 passing. Both checks now pass
in 56/56 release app tests. The UI and worker merge under the index lock.
A running request keeps its original cursor. New items after a checkpoint
use the latest destination. A busy connect or disconnect shows the
corresponding inline error. No source schema, sync or host contract changed.

### Mac

[51285184561](https://github.com/tobygodat/apple-cloud/actions/runs/51285184561)
at 13e5ac5 passed 323/323 workspace tests and the paired Mac harness.
[51287215064](https://github.com/tobygodat/apple-cloud/actions/runs/51287215064)
at 4c6d4e4 passed 324/324 including the new row spacing test. The harness
also checks both Face baselines against the menu using each font’s cap
height and hit-tests all seven settings tabs. I inspected the 59 captures
in each run, including 23 Swift and Blood pairs. Source sheets and phone
wrapping landed after this Mac run.

Counts below compare the ffb0024 baseline with 4c6d4e4. Each list count
covers the same 578 × 800 sidebar and list area, excluding reader pixels.
The other counts use whole windows.

| View | Light, old → new | Dark, old → new |
| --- | ---: | ---: |
| Inbox | 33,236 → 33,236 | 38,412 → 38,412 |
| Feeds in Inbox | 32,838 → 32,838 | 38,013 → 38,013 |
| Library | 32,604 → 32,604 | 50,532 → 50,532 |
| Comfortable Inbox | 45,664 → 45,664 | — |
| [Reading](images/lists/mac-settings-4c6d4e4.png) | 24,311 → 22,709 | 35,243 → 30,518 |
| Profile | 24,308 → 23,528 | 24,578 → 23,790 |
| Account | 29,280 → 28,500 | 29,858 → 29,070 |
| Archive | 19,585 → 19,019 | 19,370 → 18,804 |
| Feeds | 36,796 → 36,016 | 37,436 → 36,648 |
| Highlights | 32,863 → 32,863 | 33,056 → 33,056 |
| Sign in | 22,769 → 21,989 | 23,043 → 22,255 |
| Save Link | 9,412 → 9,412 | 25,381 → 25,381 |

The traffic lights, stepper symbols, label centers and Face value now
line up in Reading. Archive no longer ends in an extra rule. The cached
AppKit views still show heavier text than Swift’s window captures, even
with the same regular Inter face and 15 pt size. Remaining differences
include segment shadows and edges, search focus and the sidebar selection.
The capture paths differ, so the cause of the remaining weight difference
is unconfirmed. No pair is pixel-identical.

### iPhone

These are full-frame counts of different sRGB pixels out of 3,162,132
(1,206 × 2,622). The linked images put Swift on the left. The default
baseline is 02e5821 above. The first paired captures of Where saves go
and Readwise setup at default size are from 6f1dd1b. The XXXL baseline
is 3714465, including both source sheets. XXXL is the largest ordinary
Dynamic Type size. These numbers do not cover the larger accessibility
categories.

| Run | Revision | Size | Swift | Blood |
| --- | --- | --- | ---: | ---: |
| [51284970795](https://github.com/tobygodat/apple-cloud/actions/runs/51284970795) | 3714465 | XXXL baseline | 2/2 | 2/2 |
| [51285847028](https://github.com/tobygodat/apple-cloud/actions/runs/51285847028) | 6f1dd1b | Default | 2/2 | 7/7 |
| [51285896083](https://github.com/tobygodat/apple-cloud/actions/runs/51285896083) | 6f1dd1b | XXXL | 2/2 | 2/2 |
| [51290347375](https://github.com/tobygodat/apple-cloud/actions/runs/51290347375) | b3bdf61 | XXXL | 2/2 | 2/2 |
| [51290385179](https://github.com/tobygodat/apple-cloud/actions/runs/51290385179) | b3bdf61 | Default | 2/2 | 9/9 |
| [51297057345](https://github.com/tobygodat/apple-cloud/actions/runs/51297057345) | ca74be1 | XXXL | 1/2 | 2/2 |
| [51297121928](https://github.com/tobygodat/apple-cloud/actions/runs/51297121928) | ca74be1 | Default | 2/2 | 2/2 |
| [51302424459](https://github.com/tobygodat/apple-cloud/actions/runs/51302424459) | c87279c | Both, including ab19c9a | 2/2 | 5/5 |

Each suite includes the two capture tests. The nine Blood tests at
b3bdf61 include seven unchanged PhoneSnapshots journeys covering pinning,
narrowing the Inbox, following and filing, Library filters and Archive,
sharing between sources, Readwise backfill and refresh, and interrupted
Readwise resume. The Swift settings test at ca74be1 failed on its first
Library activation point. The paired harness now waits for the first
Inbox item before asking for that tab. No original Swift journey changed.

The new counts come from c87279c. I inspected all 48 Swift/Blood pairs
and all 15 additional journey screenshots. The latter show following
and filing, pinning shortcuts and narrowing the Inbox. Those three
unchanged journeys passed again after the merge. All 48 pairs had fewer
differing pixels than their respective baselines.

#### Default

| View | Light, old → new | Dark, old → new |
| --- | ---: | ---: |
| Inbox | 208,488 → 136,369 | 168,896 → 97,812 |
| [Library](images/lists/iphone-library-c87279c.png) | 214,397 → 133,660 | 174,785 → 94,994 |
| Profile | 283,661 → 253,682 | 161,858 → 131,192 |
| [Customize Tab Bar](images/lists/iphone-customize-tab-bar-c87279c.png) | 162,759 → 132,978 | 394,286 → 368,946 |
| Sources | 198,331 → 107,883 | 159,537 → 69,991 |
| AI Provider | 132,794 → 119,374 | 120,036 → 107,501 |
| Archive | 118,627 → 102,972 | 80,130 → 65,382 |
| Highlights | 118,610 → 105,936 | 79,095 → 67,306 |
| Appearance | 281,600 → 271,974 | 289,201 → 279,397 |
| Comfortable Inbox | 273,271 → 180,213 | 233,616 → 141,616 |
| [Where saves go](images/lists/iphone-routing-dark-c87279c.png) | 1,550,003 → 102,064 | 1,549,488 → 1,485,617 |
| Readwise setup | 793,920 → 302,758 | 733,443 → 528,753 |

#### XXXL

| View | Light, old → new | Dark, old → new |
| --- | ---: | ---: |
| Inbox | 270,471 → 227,465 | 230,824 → 188,686 |
| [Library](images/lists/iphone-library-xxxl-c87279c.png) | 316,873 → 225,951 | 277,158 → 187,186 |
| Profile | 357,212 → 343,940 | 233,704 → 222,916 |
| Customize Tab Bar | 202,118 → 185,438 | 431,964 → 419,748 |
| Sources | 272,352 → 187,696 | 233,548 → 149,751 |
| AI Provider | 163,064 → 150,506 | 149,427 → 137,732 |
| Archive | 180,964 → 142,223 | 142,100 → 104,308 |
| Highlights | 143,799 → 132,982 | 104,269 → 94,315 |
| Appearance | 438,374 → 419,895 | 438,558 → 421,808 |
| Comfortable Inbox | 356,489 → 316,571 | 316,789 → 277,774 |
| Where saves go | 1,088,899 → 173,395 | 1,089,730 → 1,013,772 |
| Readwise setup | 865,103 → 395,242 | 801,974 → 619,889 |

#### What changed and what remains

At default size, measured from the light Library frames, the first
title starts at x = 74.3 pt in both apps. Blood previously started at
76.3 pt. The first subtitle starts at y = 213.7 pt in both, previously
217.7 pt in Blood. The filter captions span 20.3–271.0 pt in Swift and
20.7–270.3 pt in Blood. The list now measures both filter font weights
and wraps titles using the available text width. At XXXL the long PDF
title in Library and the Archive title take two lines. The Archive line
break still differs. The dock and its sample use the same hairline and
selection glow. Row rules, symbol size and Comfortable excerpts still
differ.

In Customize Tab Bar the title spans x = 129.7–272 pt and both switch
tracks span 321–383.7 pt in both apps. The switches use their intrinsic
size centered within a 48 pt tap row. The sample and rows start about
2 pt higher in Blood. Its controls are positioned in a scroll document
below a native navigation bar. Shortcut marks remain smaller at XXXL.
Other differences include the Profile badge, back button, segmented
control title weights, Readwise help wrapping and button spacing.

The large dark Where saves go count mostly comes from the dimmed
Sources screen behind the sheet. Its most common background pixel is
RGB (11, 12, 14) in Swift and (17, 18, 21) in Blood. The sheet itself
uses (21, 23, 26) in both apps. The counts include those differences
and all system chrome. No phone pair is pixel-identical.

### Verification after the reader merge

Linux at e5f7ee1 passed check, lint with 17 advisories, 69/69 app release
tests, unsigned mac, sim and device builds, and 30,008 shell comparisons
with zero mismatches. That set covers 10,000 drag positions, 10,000 dock
centers, 10,000 scroll steps, four article records, three drafts and an
artwork restore. Only the comparison harness and its instructions changed
between e5f7ee1 and c87279c. Hosted run 51302424459 passed check, lint
with 17 advisories and 337/337 workspace tests before the UI runs.

The merge keeps the reader navigation bar styling and shares the native
detent block. No reader implementation or original Swift test changed in
this pass. The earlier Mac comparisons and the other original journeys
were not rerun at c87279c. This pass used demo data, fixtures and the
journeys’ loopback services. It did not test signed provisioning, real
accounts, the system Keychain or physical hardware.
