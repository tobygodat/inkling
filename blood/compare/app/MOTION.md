# Motion inventory

Swift lines at 6889d5c. Grouped by the behavior that should move. Before is source inspection of Blood at that commit. The last column records implementation scope, not test results.

| Swift file and lines | Before in Blood | Work |
| --- | --- | --- |
| Motion 10–39, TabLine 220–248 | native.animate approximated springs and replaced the animation for each path | Shared additive perceptual springs and fade |
| TabLine 103–118,191 | state.travel interpolated page progress, jumped on selection and Ask | Independent edges and wash |
| PhoneTabDock 94,185,192 | reader_fold moved tabs, editing hid them immediately | Dock visibility |
| PhoneTabDock 169–173 | Selection feedback only at commit | Tap, crossing and page feedback |
| PhoneTabDock 276–280,492,504,507,572 | shortcuts tracked line only, changed image and label in place | Lift, title, masks and labels |
| PhoneTabDock 427,436 and ProfileView 64,72,82,261,267,274,342,353,366 | customize rebuilt pins and preview | Pin changes |
| SectionView 321,330,351,378,379 and RootView 653–654 | Single reused list and detail, instant replacement | Tab arrival and uncovered controls |
| AskBar 69,445,868,875,888,895,915–916,955,970,982,985,997,1012,1021 and DockHost 97–98 | ask_screen placed and hid panel immediately, followed keyboard layout guide | Rise, fold, add, return and keyboard |
| InklingControls 21,43,91,129,135,156,199,277–278,364 | Native button tracking, settings rebuilt selected fill, static numbers | Press, thumb, number and feedback |
| AppearancePanel 315 | Static swatch outline | Selection |
| FilterPages 150–151,329,396–397 and BookFilters 63 | scrub positioned adjacent pages by hand, snapped on release and tap | Page and underline settlement |
| InboxNarrowing 82,133,136 | Immediate reflow | Chip changes |
| Shelf 470,487,532,548,569,604 and ItemList 225 | Rebound visible row pool, swipe action already faded | Insert and removal |
| ItemRow 163, ProfileView 230, ReadingDetails 64–65,75 | Text replaced, reader progress tracked manually | Number changes |
| ReadingActivity 136,140,146–147,158–159,215,230,254,296 | Rebuilt chart, marker and values | Chart transitions |
| DocumentListView 92,95 and WritingView 61,97,105,110–111 | Hidden flags on undo and review | Chrome only |
| SaveLinkSheet 46,50,100 | Immediate text replacement | Fade problem |
| PageTravel 95, PageStage 187,282 and CarriedTitle 191 | state display link with drag velocity, carried title and reduced path | Compare reversal |
| Navigator 255 | Tab state and native navigation | Check route |
| ReaderText 565,679,693,710,743,884,893 | reader_layout scroll, fold and chapter animations, distinct cap implementation | Preserve reader behavior |
| ReaderView 102,158,851,855,922,936,1011,1039,1041 and InkBlot 126 | reader_layout and reader_paper have fades and mask wash | Preserve wash |
