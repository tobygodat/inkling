# Motion inventory

Swift line numbers and Blood baseline are from `6889d5c`. The table groups all 100 matching Swift lines by behavior and includes related UIKit and AppKit paths. The before column comes from source inspection. The last column describes implementation and remaining differences. See below for what was measured.

| Swift file and lines | Before in Blood | After in Blood |
| --- | --- | --- |
| Motion 10–39, TabLine 220–248 | Approximate stiffness, replaced keyed animations | Shared perceptual springs. Additive changes preserve earlier motion and velocity. Explicit reader animations start at the presentation value when interrupted. |
| TabLine 103–118,191 | Followed page progress, jumped between tabs and Ask | One line for progress, selection and Ask. Two edge springs at 0.24 and 0.36 s with a following wash, 0.30 s for Ask. |
| PhoneTabDock 94,185,192 | Reader folded, editing hid the dock immediately | Fold, cover, return and accessibility follow reader, Ask and editor state. |
| PhoneTabDock 169–173 | Feedback only at commit | Tap and page impacts at 0.65 and 0.45, selection ticks on crossings. Uses the haptics preference. Physical intensity needs hardware. |
| PhoneTabDock 276–280,492,504,507,572 | Scrub tracked the line alone | Finger tracking, proximity lift, slot title, glyph masks, live caption, label toggle, release velocity and cancellation. Title background is simpler than Swift's gradient. |
| PhoneTabDock 427,436 and ProfileView 64,72,82,261,267,274,342,353,366 | Rebuilt pins and preview | Slot changes follow shortcut identity through pin, unpin and swap. Customize shares the dock scrub. Rebuilt profile tiles and removed icons fade. No separate reorder gesture added. |
| SectionView 321,330,351,378,379 and RootView 653–654 | Single reused list and detail, instant replacement | 16 pt list arrival with 0.4 starting opacity. Title fades in place. Restored articles and drafts stay still. Native stack retains its own push and pop timing. |
| AskBar 69,445,868,875,888,895,915–916,955,970,982,985,997,1012,1021 and DockHost 97–98 | Placed and hid panel immediately, tracked keyboard guide | Rise and return, delayed field and suggestion fades, Add, busy state, list and draft focus, keyboard guide, Mac fold and panel growth. Send symbol crossfades. No exact Swift symbol replacement or interactive keyboard curve reproduction. |
| InklingControls 21,43,91,129,135,156,199,277–278,364 | Native tracking, rebuilt fill, static numbers | Retained thumb on phone and Mac. Phone row, pill, segment and stepper presses, selection feedback. Every Mac button shares one hover, press and focus ring (`native/hover.blood`). Numbers change at once. |
| AppearancePanel 315 | Static swatch outline | Both the new and previous outline fade in reader and settings. |
| FilterPages 150–151,329,396–397 and BookFilters 63 | Tracked adjacent pages but snapped on tap and release | Slide the outgoing rendered page with the incoming content. Handoff from the drag includes the measured velocity. Underline edges move independently. |
| InboxNarrowing 82,133,136 | Immediate chip reflow | Outgoing and incoming chip fades with row displacement. |
| Shelf 470,487,532,548,569,604 and ItemList 225 | Rebound row pool, existing swipe action fade | Visible positions keyed by stable ID on count changes. Insert fade and sibling reflow. Same-count replacements, searches and filtered results do not all get Swift's row diff. |
| ItemRow 163, ProfileView 230, ReadingDetails 64–65,75 | Text replaced in place | Progress and count changes roll and fade as a whole label. Swift animates individual digits. Reused cells reset their old value. |
| ReadingActivity 136,140,146–147,158–159,215,230,254,296 | Rebuilt chart and marker | Shared day marker, bars grow from baseline, goal rule and chart move, time and totals update. Scrubbing changes the selected day directly. |
| DocumentListView 92,95 and WritingView 61,97,105,110–111 | Hidden flags on undo and review | Transition undo, notices and version controls separately from prose. iPhone copies outgoing controls only. Mac retains its existing inline review and immediate removal. |
| WritingView 61 | The review replaced the draft in one frame | The draft makes room in 0.28 s: words on their own line slide, struck words redden in place, and added words or words sent to another line fade in once there is room (`app/review_arrive.blood`). Reduce Motion fades in the new page from the first change. Back to draft and each decision still change at once. |
| SaveLinkSheet 46,50,100 | Immediate problem replacement | Short problem fade. Mac still has a separate hint. |
| PageTravel 95, PageStage 187,282 and CarriedTitle 191 | Display link used an approximate time step | Exact damped page step, preserving drag velocity and target reversal. The title flies word by word to where the page draws it, and the bar follows the page. Reduce Motion uses a 0.15 s crossfade. |
| Navigator 255 | Existing route state and native navigation | Kept route behavior. Dock arrival follows changes to the active slot. |
| ReaderText 565,679,693,710,743,884,893 | Native scroll, fold and chapter animation | Updated spring timing, additive line fold and presentation-based reversal. Existing chapter layout and cap behavior remain. On the Mac a chapter opens at once, as an article does; the page no longer blanks and fades back. |
| ReaderView 102,158,851,855,922,936,1011,1039,1041 and InkBlot 126 | Existing paper mask, fades and reader controls | Kept the paper wash. Updated related controls and readouts. No new page effect. |

## Mac

`film.sh all` films every move in `moves.txt` off screen at 60 Hz into `FILM_DIR`. `film.py FOLDER/MOVE` lists what moved after each step and when it came to rest. The reader's paper wash can't be drawn this way, and neither can dropped frames.

- Ask is one box. It grows out of its bar and shrinks back into it, with its words fixed to its top edge and cut by its sides. Its other modes swap their words at once while the same box changes height. Shorter ones stand at its foot from the first frame, and the old rows fade above them, in 0.06 s, as the top edge comes down. The bar's own words return shortly before the box is down to its size, and ride the rest of the way with it. A question sent is in its place at once, and the edge uncovers it. Lengths come to rest within half a point, so text never shifts as it lands.
- The page's fades keep one size and move with the panel's edge.
- Sections, filters and lists change at once. Only the filter's line moves. A new article replaces the old one whole: the last screen stays, live, until the worker has typeset the next, then the row, title, progress line, toolbar and text are drawn together. Mouse-down on a row starts the typesetting. A row's highlight moves in the same frame, and so does the toolbar when listening starts or stops. The mark on the words being read fades out where it was as it fades in where it goes, in 0.12 s. A popover keeps its anchor when its height changes, and AppKit resizes it in under 0.1 s; the films show that as one frame. Save Link's card and scrim fade in place, the card in about three frames.
- A button answers the pointer and the press in the next frame, both ways, and nothing in it moves. The button of an open popover or menu stays down. After a refresh or a scroll the button now under the pointer is found again.
- Settings and the reading popovers are built again on every change. The keyboard, the caret, words not yet saved and the scroll position survive it.
- One button at a fixed place shows and hides the panel, and nothing passes under it. The panel's title and icons go at once and come back when they are clear of it. A draft never moves for the panel; Ask slides aside only as far as it must.
- Under 810 points the panel fills the window but for its margins, and opening it closes Ask, which keeps its question. Going to another section shows it at once.
- Menu commands and window resizing are instant. Reduce Motion fades in the panel or Ask, takes away what they replace at once, and changes the page at once. Escape fades without movement.

## Reproducing the comparison

- Run `blood/compare/app/compare.sh` at the repository root. It samples 10,000 page steps at 30, 60 and 120 Hz against SwiftUI's actual `InklingMotion.pageSpring.update`, including both position and velocity. Baseline mismatches were 10,000. After the change there were zero. The drag/release, dock center and scroll checks each had zero mismatches in 10,000 cases too.
- Use one disposable iPhone 17 Pro simulator and temporary data roots with snapshots and fake AI enabled. Record the unchanged phone journeys `testOneLineForTabsReadingAndAsk` and `testSlideAlongAndNarrowTheInbox` for both products. Use the Proof project in this folder with the same Swift snapshot sources for Blood. Use a separate run for performance because recording adds work.
- Run `python3 blood/compare/app/motion-frames.py swift.mp4 blood.mp4`. The CSV beside each recording has one row per decoded frame. Align at the first changed frame of each gesture. The first tab tap goes from a left edge of 34 to 112 pt. The first full filter jump goes from 20 to 214 pt. Measure until the left edge first reaches the target and measure the maximum width during that interval. The detector assumes the 402 × 874 pt light layout. The gray edge can match a keyboard or dark background, so check the frames in context.
- Run `apple/motion.sh <udid> testIdle testListsSlide testReadingDetailsAndAsk` and the same three MotionMetrics tests in Proof. Compare five-run medians from the app's display link, independent of sparse video timestamps.

## Observed on 2026-12-24

Same disposable iPhone 17 Pro, iOS 27.2. The Swift Release target used the CI-profile Rust core. Blood used the simulator build with the Proof target. The machine was in use and load varied. These figures describe the runs, with no claim of a speedup.

| Journey | Swift fps | Blood fps | Swift hitches | Blood hitches | Swift longest ms | Blood longest ms | Swift hitch ms/s | Blood hitch ms/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Idle | 60.32 | 59.80 | 0 | 0 | 16.67 | 16.67 | 0 | 0 |
| Lists and filters | 56.38 | 55.78 | 17 | 16 | 74.79 | 80.82 | 60.87 | 69.68 |
| Reading details and Ask | 58.59 | 59.52 | 5 | 2 | 76.46 | 37.97 | 22.86 | 6.86 |

The table uses Blood `7e677a9`. An earlier run at `a45404f` gave 57.55 fps and 12 hitches on lists. The later list run had a longer worst frame than Swift despite one fewer hitch. Video analysis on the host overlapped the beginning of that later batch. The final fixes to the preview, review controls and cached label lifetimes came after these timing runs.

| Recorded interval | Swift | Blood | Mean absolute left / right edge difference |
| --- | --- | --- | --- |
| First Inbox → Library tap | 313 ms, peak width 52 pt | 317 ms, peak width 51 pt | 2.97 / 3.45 pt |
| First full filter jump | 413 ms, peak width 114 pt | 433 ms, peak width 114 pt | 1.69 / 2.08 pt |

Each Swift frame was compared to the closest Blood timestamp relative to first motion. The 31 dock pairs differed by at most 8.33 ms, and the 26 filter pairs by at most 3.34 ms. The dock comparison used the follow-up recording at `af66583` and the filter comparison used `7d35b07`. The reader Ask edge settled at y=679 pt in Swift and y=674 pt in Blood. The list Ask edge was initially at y=726 pt in Blood. With focus restored it reached y=432 pt against Swift's 429 pt. The Swift capture showed the keyboard's first-use tip. Both keyboards started at the same height.

With the system Reduce Motion switch on, both products passed the line journey. On the first tap, blue intensity fell at x=51 and rose at x=129 while the midpoint x=90 stayed at background color. Across the fade the maximum blue minus red at that midpoint was 0 in Swift and −2 in Blood. For each coordinate the sample averaged a ten-point strip on each row and took the maximum across y=772…787.

## Journey coverage

- Both apps passed the matching tab, reader, Ask and Inbox narrowing journeys. Blood also passed the page reversal journey with interrupted openings, the back button, reopening and the writer's horizontal choices.
- Blood passed the archive and restore journey, Ask with citations across tabs, pin and Customize, and the tab return check at 0, 60, 180 and 350 ms. Pin and Customize also passed with Reduce Motion.
- The first appearance run crashed when a cached string was released before comparison. The corrected build passed the full appearance journey, the complete light and dark activity journey, the tab return check and the writer review and relaunch journey. The earlier shortened activity run is excluded. The two debug-modified Swift test files were restored to the versions on main.
- Mac verification used offscreen snapshots and the isolated writer proof with fake AI, including fold, open, Add, review and answer. Mac motion was not measured on a visible display. The simulator cannot establish physical haptic quality.
