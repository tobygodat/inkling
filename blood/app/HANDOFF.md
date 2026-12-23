# App shell handoff, December 22

Stopped for a machine move. Local branch t3/blood-port-app-foundation-astra
fast-forwarded to aaac8df from t3/set-up-blood before this WIP. Use the
merged apple/ source, including PR 84, over older individual PNGs. Read
blood/PORTING.md, native/README.md and repo AGENTS.md. Never touch real
library data, Keychain, paid APIs, Simulator.app or focus. Use temporary
INKLING_DATA_DIR, INKLING_SNAPSHOTS=YES, INKLING_FAKE_AI=1, timeouts and
private disposable simulators. No signing, installing on devices or pushing.

## State

- fd9b8d6 is the previous partial foundation. See README.md and
  ../compare/app/RESULTS.md for those earlier results only. The earlier
  standalone journey, resize, baseline, 1,000 navigation cycles with zombies
  and leaks and 10,000 Swift drag/release comparisons passed. The earlier
  unchanged page journey failed on open-profile after the full swipe.
- This WIP passed blood check after the last code edits and built the sim
  bundle and test target. Workspace lint printed large-copy advice for
  xml.Token and zip.CdEntryMeta. No fresh full test, Mac render or visual
  verdict. The paired run was stopped during the Swift reference journey.
  Its processes were stopped and its simulator deleted. No jobs to resume.
- header.blood and list.blood now mount a native iPhone navigation bar,
  filter strip with pan, search field, add button, thumbnails, dividers
  and progress marks. build.sh bundles Demo pictures. Mac header has a
  preliminary search/filter strip. Layout and taps have not been seen yet.
- registry.blood and state.blood inset the dock, change the last slot to
  Profile as explicitly requested, and try folding the dock on scroll.
  main.blood has draft filter, scroll, overlay and navigation actions.
  overlays.blood and ios/phone.blood add the options, chips, Ask backdrop
  and a UINavigationController for Profile and Sources. FoundationJourney
  expects tab-profile. These are unfinished and untested.

## Known gaps and next work

1. Fix navigation. The list uses a standalone UINavigationBar inside the
   hidden system bar's controller. Pushing Profile unhides the outer bar
   but returning doesn't yet hide it again. Profile and Sources only have
   minimal chrome. Page back is still a plain button. Check system bar
   ownership, interactive pop, swipe interruption and restoring scroll
   position across launch. The heading does not collapse. Use system glass
   and title controls. The custom page gesture still needs scroll arbitration.
2. Explicit request says Profile last. Merged Navigator.loadPinnedShortcuts
   defaults to Appearance and unchanged TabLineSnapshots targets Appearance
   by name. Resolve this conflict with the parent. Do not fake identifiers.
   PageJourneys also ends with editor keyboard and Ask word suggestions.
   Do not build the full writer, reader or Ask conversation in this lane.
3. Fix filters (strip widths, hidden rows, chips obscuring controls, search
   filtering, unread/source behavior), Ask edge and layout. Add tag 40 has
   no save-link flow. Missing-icon journey uses SharedPageServer, a real
   persisted library and artwork refresh on relaunch. Test all four methods
   listed below. Current list is hardcoded to three mounted rows and must
   switch to reusable cells, with screen-local actions and state. Move font,
   defaults and accessibility updates out of per-frame travel where possible.
4. Mac shell still needs titlebar/sidebar toggle, aligned icon and count
   rows, matching background, native reader toolbar and bottom glass Ask
   pill instead of sidebar Ask, metadata, margins, spacing and pictures.
   Recheck compact Mac layout and stress tests. Make same-size side-by-side
   Swift/Blood pairs under compare/app and document differences.
5. Real service integration has NOT started. services.blood still has the
   demo bundle and settings.blood a partial JSON patcher. Wire books.library,
   core.documents, core.store, core Ask/providers and native Keychain behind
   the contracts using isolated fixtures only. Preserve unknown settings
   keys. No sync package in aaac8df. Seed full Demo documents and books as
   in Swift. Current data is article paragraphs, book metadata and excerpts.

## Reproducing on another Mac

Run from blood/ with ~/.blood/bin on PATH. Generate matching Swift bindings
and XCFramework from current sources. An older cached bridge lacked
Library.unfinishedArticles and finishArticle. After replacing it use a fresh
DerivedData path to avoid stale module headers. I built Swift in a temporary
copy of apple/ with xcodegen generate then xcodebuild build-for-testing
-scheme PhoneSnapshots -destination 'generic/platform=iOS Simulator'
-derivedDataPath "$D/derived" INKLING_BUNDLE_ID=com.tobygodat.inkling.bloodproof
CODE_SIGNING_ALLOWED=NO. The Mac reference should use the headless
MacSnapshots scheme and temporary output per apple/snap.sh.

app/snap.sh iphone now defaults to this checkout's unchanged Phone sources.
Set INKLING_CORE to the generated InklingCore directory, INKLING_FIXTURES
to the fixture folder and INKLING_RUNTIME to an installed runtime identifier
(default iOS-27-2). Optional INKLING_SWIFT_APP points to the unsigned
derived/Build/Products/Debug-iphonesimulator/Inkling.app. It swaps bundles
on the same private simulator and runs the Swift filter journey before
Blood. Verify the swap actually changes the installed binary and reset
preferences between runs. Compare reference/ and shots/ in the printed
temporary directory. The attempted command was

    app/snap.sh iphone FoundationJourney \
      PhoneSnapshots/testSlideAlongAndNarrowTheInbox \
      PhoneSnapshots/testSwipeAPageBackAndTurnItRound \
      PhoneSnapshots/testOneLineForTabsReadingAndAsk \
      PhoneSnapshots/testAMissingIconComesByItself

The standalone FoundationJourney needs no Swift bridge when run alone.
compare/app/compare.sh still references the old remote branch. Change its
PageStage source to the checkout on the new machine.
