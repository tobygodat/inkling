# Inkling for iPhone

The iPhone app. A Swift UIKit host (`app/`) mounts the shared views (`inkling_ui::Inkling` with
`FormFactor::Phone`) from a Rust static library (`inkling-ios`, `src/lib.rs`), on GPUI Kit through
a patched `longbridge/gpui-mobile`. This folder is its own Cargo workspace.

Proof is in `docs/screenshots/ios/`, from the iPhone 18 Pro Simulator, iOS 27.2: the scripted run
on 2026-11-12, the hand-driven shots on 2026-11-11.

## Run

```
ios/run.sh <agent-device> --fake-ai
```

`run.sh` fetches and patches gpui-mobile, builds the static library, generates the Xcode project
with xcodegen, builds the Simulator app, then installs and launches it through the `agent-device`
command the T3 device tools return (`device_open`). With no `agent-device` it only builds and prints
the app's path.

Launch flags work in Debug builds only; Release ignores them:

- `--fake-ai` sets `INKLING_FAKE_AI=1`: canned answers, keys in memory. No provider is called and
  the Keychain is never touched.
- `--memory-keys` sets `INKLING_MEMORY_KEYS=1`: keys in memory and the real providers. Use it for
  the missing-key path. Asking without a key opens the key screen and calls nothing.
- `--probe-typing` sets `INKLING_PROBE_TYPING=1`: the app logs at Debug, which includes the time
  from each typed character to its painted frame. `bench.sh` reads it.

With neither flag the app reads keys from the Keychain through `inkling_core::default_keys()`.

`testflight.sh [build number]` archives a Release build of the GPUI iPhone app (`ios/`) for a real
iPhone under bundle ID `com.tobygodat.inkling` ("Inkling") and uploads it to TestFlight. The build
number defaults to the UTC time (`20261111.2220`), so each upload is higher than the last. Release
builds read keys from the Keychain and call the real providers.
Before uploading it checks every framework symbol the binary imports against the public iPhoneOS
SDK headers, because App Store Connect rejects private API use (ITMS-90338). Build 20261111.2229
was rejected for `CGContextSetFontSmoothingStyle`, which core-graphics links through an unused
wrapper. Fat LTO in the release profile drops it. Xcode's signed-in account signs the build, because only
an account may use the cloud-managed distribution certificate; an API key gets `Cloud signing
permission error`. `altool` then uploads it with the App Store Connect API key stored in the login
Keychain under `inkling-app-store-connect` (`key-id`, `issuer-id` and `p8`, the .p8 file in base64).

`apple/ota.sh [build number]` ships over-the-air builds of the native SwiftUI iPhone app (`apple/`),
not the GPUI host here. It builds a Release archive under bundle ID
`com.tobygodat.inkling.dev` with display name "Inkling Dev", signs it for development (`debugging`,
team Q6NAWA42Y2) with the "Inkling Dev Development" profile and the local Apple Development
identity, so no Xcode account is needed and only the iPhones in that profile can install it, uploads
the .ipa to `inkling-server` and prints a link. Open the link on the iPhone within 24 hours and tap
Install. Because it has its own bundle ID, it installs beside the GPUI TestFlight app
(`com.tobygodat.inkling`, "Inkling") and keeps its own sandbox data (documents, library, settings)
and its own Keychain sign-in and API keys. It sends nothing to Apple, so any thread on Toby's Mac
may run it without asking. The upload token comes from the login Keychain (service `inkling-ota`,
account `upload-token`) and goes to `curl` on stdin, so it is never in a file, an argument or the
log. `INKLING_SERVER` points it at another Worker. Only the newest five builds are kept, and each
link opens one build, never "latest". See [Over-the-air builds](#over-the-air-builds) for the
one-time setup.

`snap.sh <agent-device>` (or `AGENT_DEVICE=<agent-device> snap.sh`) is the scripted proof; see
[The scripted run](#the-scripted-run).

`keys.sh <agent-device> "<text>"` types on the English on-screen keyboard by tapping keys (lowercase
letters, space, `<` for delete, `/` for Return, and `#` when a space follows it).

`bench.sh <agent-device>` types 50 characters into a 5,000-word draft in the installed Debug build
and prints the median and the worst time from a typed character to its painted frame. On
2026-11-12 the live page measured a 14.7 ms median over three runs, and the text area it
replaced 13.6 ms. Both are Debug builds on the Simulator, so they are a floor for a real iPhone.

## Optional e2e suite

`ios/e2e/` uses the official `e2e` runner (`@e2e-dev/mobile`) against a Debug simulator build with
canned AI, in-memory keys, and no e2e model provider or telemetry. It shadows `ios/snap.sh` across
all 8 lanes (69 steps) and is not a CI gate yet.

With Xcode and Node 22.22.3+, 24.8+, or 26+, boot a dedicated iPhone 18 Pro simulator
with no Inkling install, then run from the repo root:

```sh
cd ios/e2e
npm ci --ignore-scripts
INKLING_E2E_SIMULATOR=<simulator-uuid> npm run smoke   # single editor smoke test (~6 s)
INKLING_E2E_SIMULATOR=<simulator-uuid> npm test        # full 9-file (69-step) suite
```

The runner builds and installs Inkling only on that simulator, disables e2e telemetry, and fixes
the status bar for screenshots. The install and test drafts remain there afterward; use a fresh
disposable simulator for the next run. Run this only against a simulator set aside for testing, not
a device or simulator you write on. Reports and traces are local under `ios/e2e/.e2e/` and are not
committed.

## What the host does

- The data folder is `Application Support/Inkling` inside the app's sandbox. Swift passes it to
  `inkling_ios_register` before GPUI starts.
- The GPUI view sits between the top safe area and `keyboardLayoutGuide`, so the page, the quick
  actions and the ask field stay above the keyboard, and above the home indicator when it is down.
- Source Serif 4 and Inter come from `inkling-ui`. GPUI Kit's icons come from `gpui-kit-assets`,
  registered with `gpui_mobile::ios::ffi::set_asset_source` (patch 0003).
- A `CADisplayLink` drives frames.
- The library's host (`app/Inkling/Books.swift`, TOB-460). Find books searches the app's
  Documents, which the Files app shows as "Inkling" (`UIFileSharingEnabled`), and every folder the
  reader allowed with Search another folder. Those are kept as security-scoped bookmarks in
  `book-folders.plist` beside the data folder and opened at each search, which holds their access
  until the next one, so chosen books are read in place. Add shows the system document picker for
  EPUBs and PDFs and copies them in. iCloud files not downloaded yet are hidden placeholders and are
  skipped. Rust asks through `inkling_host_pick_books`, `inkling_host_pick_folder` and
  `inkling_host_book_folders`, and Swift answers a picker through `inkling_ios_picked`.
- `app/Inkling/PrivacyInfo.xcprivacy` declares the required-reason APIs the binary imports
  (`nm -u`): the `stat` family (C617.1 for the app's own files, 3B52.1 for books in folders the
  reader picked), `mach_absolute_time` (35F9.1) and `fstatfs`/`fstatvfs` (E174.1). Check it again
  with `nm -u` after adding a dependency.

## Patches to gpui-mobile

gpui-mobile is pinned to `7548ebc4b24f00494af9976af8852c7163ded9ce`. `fetch-mobile.sh` clones it into
`target/gpui-mobile`, discards local edits there and applies `patches/*.patch` in order.

- `0001-gpui-pre-0.3.12.patch` moves it to the GPUI that GPUI Kit 0.9.1 is built on.
- `0002-uitextinput-bridge.patch` is the text-input bridge below.
- `0003-assets-and-return-key.patch` adds `set_asset_source`, so the kit's icons load, and sends
  the keyboard's Return as GPUI's Enter key. Before it, Return arrived as `insertText:"\n"`, which a
  single-line kit `Input` drops, so Return in the ask field never sent and Return in the key field
  never saved.
- `0004-paste-control.patch` puts a system `UIPasteControl` above the keyboard, so text copied in
  another app pastes. See [Paste from another app](#paste-from-another-app).
- `0005-system-selection-ui.patch` makes UIKit's own caret, handles and edit menu work over a GPUI
  input. See [The page's selection](#the-pages-selection).
- `0006-clipboard-write.patch` fixes Copy. gpui-mobile handed the pasteboard a Rust string as a C
  string, with no NUL at its end, so a copy longer than a few words read past it and cleared the
  pasteboard.
- `0007-typing-probe.patch` logs, at Debug, the time from the keyboard's `insertText:` to the frame
  that shows it.
- `0008-ios-a11y-tree.patch` gives UIKit the accessibility tree GPUI builds. See
  [Accessibility](#accessibility).

To change gpui-mobile, edit `target/gpui-mobile` in place, run `patches/refresh.sh` (it rewrites
the last patch from the working tree, so a change to an earlier patch needs the later ones taken
out first), then build. `run.sh` re-fetches, so an edit not yet captured
by `refresh.sh` is lost.

## The text-input bridge

Before TOB-430, gpui-mobile typed through a hidden 1x1 `UITextView` that it cleared after each
commit, so iOS never saw the document. Autocorrect and auto-capitalisation were forced off, and a
tapped suggestion replaced a range in the empty scratch buffer, so only the trailing space arrived.

The bridge replaces that view with `GPUITextInputView`, a `UIView` that conforms to `UIKeyInput`,
`UITextInputTraits` and `UITextInput` and answers every call from GPUI's `PlatformInputHandler`,
the same handler GPUI uses for `NSTextInputClient` on the Mac. Positions are UTF-16 offsets into the
GPUI document (`GPUITextPosition`, `GPUITextRange`). It lives in
`src/ios/window/text_input_view.rs` in gpui-mobile.

| UIKit asks | The bridge answers with |
| --- | --- |
| `textInRange:`, `beginningOfDocument`, `endOfDocument` | `text_for_range`, `text_length_utf16` (or a clamped `text_for_range`) |
| `selectedTextRange`, `setSelectedTextRange:` | `selected_text_range`, `set_selected_text_range` |
| `markedTextRange`, `setMarkedText:selectedRange:`, `unmarkText` | `marked_text_range`, `replace_and_mark_text_in_range`, `unmark_text` |
| `insertText:`, `replaceRange:withText:` | `replace_text_in_range` |
| `deleteBackward` | GPUI's Backspace key, or a delete inside the marked range |
| `firstRectForRange:`, `caretRectForPosition:`, `selectionRectsForRange:` | `bounds_for_range`, `selection_bounds_for_range`, `element_bounds` |
| `closestPositionToPoint:`, `characterRangeAtPoint:` | `character_index_for_point` |
| `autocorrectionType`, `autocapitalizationType`, `spellCheckingType`, `returnKeyType` | the focused input's `TextInputConfiguration`, which GPUI pushes through `set_text_input_configuration` |

Three rules keep the keyboard and the document in step:

- UIKit has to hear about changes it did not make: a tap that moves the caret, a paste from the
  kit's menu, focus moving to another input. After each drawn frame the bridge compares the
  document (focus, length, selection, marked range) with what UIKit last saw and calls the input
  delegate's `textWillChange`/`textDidChange` or `selectionWillChange`/`selectionDidChange`.
- Edits UIKit makes itself record what UIKit now sees, so they never echo back. An echo resets
  the keyboard and drops its pending correction.
- Told that the selection moved, UIKit collapses it to its end from inside that same call. The
  bridge ignores selection writes UIKit makes while it is being notified. Without this, a word
  the kit selected by double tap or long press collapsed to a caret.

GPUI calls `set_text_input_configuration`, `show_soft_keyboard` and `hide_soft_keyboard` from inside
its own update, where the input handler cannot run. UIKit reads the document back while it
reloads, so `becomeFirstResponder`, `resignFirstResponder` and `reloadInputViews` run on the next
run-loop turn.

The app opts in per input. The page asks for autocorrection, suggestions and sentence capitals in
`text_input_configuration` (`ui/src/live/input.rs`), and the feedback field with the kit's
`.autocorrect(true).autocapitalize(Autocapitalize::Sentences)`. The kit's default is off.

Inline predictions (iOS's grey ghost text) are off (`inlinePredictionType = No`). UIKit would send
them as marked text, which GPUI would draw as a real composition.

## Accessibility

`IosWindow` implements `PlatformWindow::a11y_init` and `a11y_tree_update`
(`src/ios/window/accessibility.rs` in the patched gpui-mobile). The GPUI view answers UIKit's
`accessibilityElements` with one `UIAccessibilityElement` per control, input, image, heading or
labelled text in GPUI's tree, in tree order. Each carries its label, its value, its traits (button,
link, image, header, search field, selected, not enabled) and its frame. An element's
`.accessibility_id(..)` becomes its `accessibilityIdentifier`, and the controls in `ui/` set it to
their element id, such as `cog` or `show-reading`. A container gives no element, and a button's children make its label when it has
none. A password input's value is left out.

A dialog hides what it is drawn over. Every element before it in the tree keeps only the largest
part of its frame the dialog leaves showing, and an element it covers whole is left out. The
iPhone's Appearance sheet and the find bar are dialogs, so while the sheet is open the page reads
only above it and the ask field and Send are gone, and while Find is open the header's buttons
under it are gone. The contents list, the footnote, the held book's Delete and the highlight pill
cover only drawn text, which has no elements.

The focused input is the bridge's own `GPUITextInputView`, set at the input's frame, in the
place of the input's element. UIKit reads the document, the caret and the typing from it,
and the page is not read twice.

GPUI builds the tree only while it is active, so an app nobody reads costs nothing. It is active
while VoiceOver or Switch Control runs, with `GPUI_A11Y_ACTIVE=1`, and for 30 seconds after UIKit
last asked the view for its elements, as an `agent-device` or XCTest snapshot does. The first
snapshot after a quiet spell can come before GPUI's next frame and miss the elements; ask again.

`docs/screenshots/ios/a11y/` holds one run's snapshots and screens: the elements before the page
is tapped, Appearance and Reading pressed by their labels, and the focused text input after.

## The page's selection

The page is the live editor, not a kit input, so nothing in the kit draws its handles. UIKit
does: `ios/src/lib.rs` calls `gpui_ios_set_system_selection_ui(window, true)` when the page takes
focus and `false` when it loses it, because the kit's inputs still draw their own. Patch 0005 is
what that needed.

- **Where UIKit draws.** UIKit puts its caret, highlight and handles in the view its
  `UITextInteraction` is on, and a GPUI input is only a region of one view. So the interaction
  goes on a canvas the size of the GPUI view, inside a clip view that takes the focused input's
  bounds (`element_bounds`). The canvas keeps GPUI's coordinates, and nothing shows over the
  header when the selection scrolls out of the page.
- **Keeping it in step.** GPUI lays text out when it draws. After each drawn frame the bridge
  calls `setNeedsSelectionUpdate` on UIKit's `UITextSelectionDisplayInteraction`, so the caret
  follows an edit and the handles follow a scroll. It also activates that interaction when it
  attaches, since the view is first responder by then and UIKit would show no caret. After a
  text change GPUI made (a paste), it tells UIKit the selection changed as well as the text.
- **The edit menu.** UIKit looks for each action's target up the responder chain of the view the
  interaction is on. The bridge's text input view is a subview of the GPUI view, so it is not on
  that chain, and the menu had no Cut, Copy or Paste. The GPUI view now answers `targetForAction:withSender:` with the
  text input view, which performs Cut, Copy and Paste as GPUI's `ctrl-x`, `ctrl-c` and `ctrl-v`
  and Select All through the input handler. When the same selection moves (a scroll), the bridge
  dismisses the menu, as a text view does.
- **Whose touch it is.** Both UIKit's recognizers and GPUI see every touch. For a tap UIKit acts
  first and GPUI's tap lands last, in the same event, so the editor places the caret on the
  tapped character and selects the double-tapped word. UIKit would snap a tap to a word boundary
  and would take a short scroll for a tap, so the bridge turns down a caret UIKit sets while the
  finger is making a tap or a pan, and tells UIKit to read the selection again. A finger that
  rests 400 ms is UIKit's long press, and its caret is kept. The editor claims a touch that
  starts on a handle and a long press, so GPUI neither scrolls nor taps under them.

## Paste from another app

A writer copies their API key on the provider's site and pastes it. iOS lets an app read text
another app copied only when the user asked for the paste through system UI: the edit menu's
Paste, a `UIPasteControl`, or a hardware ⌘V. Any other read goes to the `pasted` daemon without an
authentication message (`AuthenticationMessageMissing`), which prompts on a device and, on the
Simulator, fails to show the prompt and refuses the read (`PBErrorDomain Code=13 "Operation not
authorized."`, then `UserRecentlyDeniedItemAccess`, "Paste denied silently"). The kit draws its
own Paste in GPUI and reads `UIPasteboard` from its action, so iOS never sees that tap as consent.

Patch 0004 gives the bridge view a `UIPasteControl` as its `inputAccessoryView`. It shows above
the keyboard for every GPUI input: the page, the ask field and the key field. Its tap calls the
view's `pasteItemProviders:`, and the bridge runs the focused input's own Paste action right
there (`ctrl-v`, the kit's binding off the Mac). That read carries the control's consent
(`AuthMessageAuthentic`, "Paste allowed silently"), and the kit's rules still apply: a
single-line input drops newlines, a read-only one ignores the paste.

The page also has Paste in UIKit's edit menu now (see [The page's selection](#the-pages-selection)).
The control stays, because the ask field, the key fields and the feedback field are kit inputs
with the kit's own menu, and because it is one tap with no selection to make first.

## Taps in the review

GPUI's `InteractiveText::on_click` never fires on a touch screen. GPUI's gesture recognizer
dispatches a tap's mouse down and mouse up in one call (`gpui-pre` `window.rs`,
`dispatch_recognized_touch_gesture`), and `InteractiveText` only registers its mouse-up listener on
the paint after it sees the mouse down. So `ui/src/review.rs` gives the review an ordinary
`on_click` and hit-tests the change ranges with `TextLayout::index_for_position`.

## Proved on the Simulator

| Behaviour | Shot |
| --- | --- |
| Empty page with its placeholder, header with the way to the key screen | `01-empty` |
| Typing with autocorrect ("teh", "becuase") and auto-capitalisation ("i", "she") | `02-typed` |
| Done puts the keyboard away; actions and ask field stay | `03-keyboard-down` |
| Ask field above the keyboard | `04-ask-typed` |
| Asking: version bar with progress and Cancel, keyboard down | `05-asking` |
| Review: version bar, changes inline, sheet on the first change | `06-review` |
| Next steps to the following change | `07-next` |
| Tapping a change selects it in the sheet | `08-change-tapped` |
| Use accepts it and the sheet moves to the next pending change | `09-used` |
| Keep rejects it and the sheet moves on | `10-kept` |
| Accept the rest applies the rest and returns to the draft | `11-accept-rest` |
| Double tap selects a word (the text-area page, with the kit's handles; the live page's are in `snap/live-select`) | `12-word-selected` |
| Find a word with the keyboard up | `13-find-a-word` |
| Other wordings in the sheet, 44 pt rows | `14-other-words` |
| Choosing a wording, then Use | `15-wording-chosen`, `16-wording-used` |
| A pure insertion offers "Leave it out" | `17-fix-grammar` |
| Nothing to change | `18-nothing-to-change` |
| Key screen | `19-keys` |
| Typing a key, Return saves it and puts the keyboard away | `20-key-typed`, `21-key-saved` |
| Back on the page, the header names the provider | `22-back-with-key` |
| Return in the page makes a new line | `23-return-newline` |
| Return in the ask field sends; a long change truncates in the sheet | `24-return-sends` |
| The draft survives a relaunch | `25-no-key-page` |
| Asking with no key opens the key screen | `26-missing-key` |
| A key copied in Safari's address bar (fake) | `28-copy-in-safari` |
| The system Paste control above the keyboard on the key screen | `29-key-field-paste-control` |
| Paste puts the key copied in Safari into the key field, shown revealed | `30-key-pasted-from-safari` |
| The same Paste works in the page | `31-page-pasted-from-safari` |

Driven by hand with `agent-device` and `keys.sh`: every row above, on the text-area page the
live editor replaced. The scripted run below proves the same page behaviour on the live editor.

## The scripted run

`snap.sh <agent-device>` uninstalls the app, builds and installs it through `run.sh` with
`--fake-ai`, drives the main flow through `agent-device` and saves each step's screenshot to
`target/snap/ios/`. A step and its screenshot go by the step's name, with no number, so adding a
step renames nothing. A passing run copies into `docs/screenshots/ios/snap/` only the steps with no
screenshot there yet and the steps named after `<agent-device>`. Name the steps whose screen your
change alters, as in `snap.sh <agent-device> books-library books-epub`, and commit those. Two PRs
then meet in that folder only on a screen both changed. It stops with a non-zero exit at the first
failed check. A run takes
about three and a half minutes, the build included. Every `agent-device` call goes through
`device.sh`, which runs it again when the shared daemon answers "Remote daemon is unavailable".
Other sessions on the Mac cause these gaps, and they last from a few seconds to a minute.

| Step | Checked | Screenshot only |
| --- | --- | --- |
| Launch on an empty page | the saved draft is empty | `empty` |
| Type a line on the keyboard, paste a second part with the Paste control | the saved draft is exactly the typed and pasted text | `written` |
| Done | | `keyboard-down` |
| Fix grammar | | `review` |
| Tap the "teh" change, Use it, Keep the next one | | `change-tapped`, `used`, `kept` |
| Accept the rest | the saved draft has the used and accepted changes and not the kept one | `accepted` |
| Open the key screen | | `keys` |
| Paste a fake key with the Paste control, reveal it | | `key-pasted` |
| Return saves | `settings.json` appears only now | `key-saved` |
| Back to the page | | `back-with-key` |
| Scroll the key screen, paste a fake feedback link, Return saves it | no file in the data folder holds `#k=` | `link-saved` |
| Back, then Feedback in the header | | `feedback-open` |
| Type "bigger margins", Done, Send | `sent-feedback.json` holds "Bigger margins" and not the draft | `feedback-sent` |
| Save a link on an `.invalid` host, send "a darker caret" | the failed send adds nothing to `sent-feedback.json` | `feedback-failed` |
| Relaunch on an empty draft, tap the page, type a line | the saved draft is the line, and the Paste control shows, so the keyboard is up | `live-typed` |
| Type `# title`, Return twice, a line | the saved draft is the heading, a blank line and the line; the heading is drawn large (by eye) | `live-heading` |
| Type "becuase" and a space | the saved draft says "because" | `live-autocorrect` |
| Type "rive", tap "river" in the suggestion bar | the saved draft ends "river " | `live-suggestion` |
| Relaunch on two blocks, double tap "light" | Copy in UIKit's menu puts "light" on the clipboard; the handles show (by eye) | `live-select` |
| Double tap "paragraph" in the second block, drag its start handle into the first | Copy puts the source from "light" to "paragraph" on the clipboard, blank line included | `live-handles` |
| Tap the end of the second block, Paste | the saved draft is the two blocks and then the copied source | `live-paste` |
| Relaunch on a draft with a heading, an inline formula and a block formula | the draft is unchanged and the shot is 1206 px wide (3x); both formulas are drawn and sharp (by eye) | `live-maths` |
| Relaunch on a misspelt line, Fix grammar, Use the first change, Keep the other three | the saved draft holds that one change | `live-review` |
| Relaunch on two blocks, tap the first line | the accessibility snapshot's focused page reads the draft's source | `a11y-ios` |
| The same page | its node is at least 44 pt tall | `a11y-target` |

After every tap it also checks that Inkling is still the foreground app, so a crash fails the
step. The pasted part carries the misspellings the fake Fix grammar corrects (`i`, `dont`,
`wich`, `teh`), because the keyboard's autocorrect would fix them while typing. The script's
clipboard is set with `agent-device clipboard write`, which iOS treats as another app's copy.
The header's controls, the kit's buttons and the page reach the accessibility tree (see
[Accessibility](#accessibility)), but the script's taps on them are still coordinates, all in
`point()` at the top of the script. The review's changes and the chips have no node of their
own. The Paste control, UIKit's edit menu and the suggestion bar are pressed by their labels.
UIKit sometimes closes the edit menu a double tap opened, as the keyboard reloads after the tap;
`menu` then taps inside the selection, which opens it again. The live
steps open their drafts by writing `draft.md`, which the app moves into `documents/`, and
relaunching, because the keyboard has no `$` or
`*` within `keys.sh`'s reach.

Still driven by hand on the live page: a long press and its loupe, a drag on the end handle, Cut,
Select All, a tap inside the selection (it brings the menu back), scrolling with a selection, and
the two switches (now in the Appearance sheet's Drawing section).

Done and declined feedback and Restart are proved by `mac/snap.sh`, which also renders the
phone layout of the list (`19-iphone-feedback`). The iPhone lists its items as waiting until a new
iPhone build carries their records.

`cargo-ios.sh` sets `INKLING_BUILD` to the commit count, so the feedback body names the build.


## Reading on iPhone

The library, reading, paged mode, Contents and the Write and Read toggle are the shared views. On
2026-11-13 they were proved on a dedicated iPhone 18 Pro Simulator (iOS 27.2), booted with
`simctl` and driven with Claude Code's own Simulator tool, because that session had no T3 device
tools. The shots are in `docs/screenshots/ios/books/`.

| Behaviour | Checked | Shot |
| --- | --- | --- |
| Read with nothing read since launch opens the library; Find books lists both fixture books from Documents, the EPUB ticked and the PDF not | | `00-found` |
| Tick the PDF | | `01-find-books` |
| Add 2 books | `library.json` holds both | `02-library` |
| Open the EPUB in paged mode (`settings.json`) | the progress line counts 42 pages | `03-epub-paged` |
| A tap on the page's right third turns it | the saved place moves to 0.0199 of the chapter | `04-page-turned` |
| Contents, 44 pt rows | | `05-contents` |
| Chapter I from Contents | the saved place is chapter 1 at its start | `06-chapter-one` |
| Write | the draft is unchanged | `07-write` |
| Read goes back to the book | Chapter I, page 1 of 8 | `08-read-again` |
| The PDF from the library | it is the book opened last | `09-pdf` |
| Add shows the system document picker; Cancel returns to the library | | `10-add-picker` |

The same steps are the `books-*` steps at the end of `snap.sh`, written in `agent-device` commands
with the same points. That lane has not run end to end yet: it needs an `agent-device` from the
T3 device tools.

Driven by hand: picking files in the system picker after Add, and Search another folder (the folder
picker, the bookmark, a search that finds books there without asking again, and reading a book
from that folder after a relaunch).

## Appearance on iPhone

A 44 pt cog before the Write and Read toggle opens Appearance for the view on screen, as a sheet
over the lower 60% of the screen. Proved on 2026-11-14 on a dedicated iPhone 18 Pro Simulator
(iOS 27.2), driven with taps; the shots are in `docs/screenshots/ios/appearance/`.

| Behaviour | Checked | Shot |
| --- | --- | --- |
| A Night look and Georgia from `settings.json`: the page, the status bar and the safe areas follow it | | `01-night-from-settings` |
| The cog opens the sheet over the page, with the page above it | | `02-sheet-on-page` |
| The same over a book | | `03-sheet-in-book` |
| Sync off, then Sepia | `settings.json`: reading Sepia, writing still Light | `04-sepia-sync-off` |
| Sync on | writing becomes Sepia too | `05-sync-on` |
| One quick swipe in pages | it turns one page (8 to 9) | `06-paged-swiped` |
| Paged, Scroll, Paged | the same lines at the top each time, back on page 9 of 42 | `07-paged-before`, `08-scroll-holds`, `09-paged-again` |

Those runs found three bugs, fixed here. A fling turned three pages for one swipe. A tap on an
empty part of the sheet reached the page under it. And a book shown only in pages lost its place
on switching to Scroll; `mac/snap.sh` now checks that case.

The `appearance-*` steps at the end of `snap.sh` drive the same flow in `agent-device` commands.
Like the books lane, they have not run end to end yet.

## Over-the-air builds

Channels use separate bundle IDs so both stay installed on the same iPhone:

- **TestFlight (`ios/testflight.sh`):** the GPUI iPhone app (`ios/`), `com.tobygodat.inkling` ("Inkling").
- **Over-the-air (`apple/ota.sh`):** the native SwiftUI iPhone app (`apple/`), `com.tobygodat.inkling.dev` ("Inkling Dev").
- **TestFlight from the cloud (`apple/testflight.sh`, the TestFlight workflow):** the native app
  under the TestFlight app's bundle ID, `com.tobygodat.inkling` ("Inkling"), signed for the App
  Store on a GitHub macOS runner. It replaces the GPUI app on the iPhone. See
  [TestFlight from the cloud](#testflight-from-the-cloud).

Because iOS isolates each bundle ID's sandbox and Keychain access group, Inkling Dev keeps its own
data (documents, books, settings) and its own Google sign-in and API keys, separate from the
TestFlight app.

The page holds `itms-services://?action=download-manifest&url=<manifest>`. iOS fetches the
manifest and the .ipa outside Safari, with no cookies, so every URL carries its own HMAC signature
and expiry: the page signs the manifest's URL and the manifest signs the .ipa's.
`server/src/builds.ts` serves them, naming `com.tobygodat.inkling.dev` ("Inkling Dev") in
`manifest.plist`.

One-time setup, on the Mac:

1. Enable R2, create the bucket, make the upload token and deploy the Worker, as
   `server/README.md` says under "Over-the-air builds". Its step 3 puts the token in the login
   Keychain and in the Worker in one go.
2. Register the iPhone's UDID on team Q6NAWA42Y2. Connect the iPhone to the Mac, select it in the
   Finder and click the line under its name until it shows the UDID, then copy it. Add it at
   developer.apple.com, under Certificates, Identifiers & Profiles, Devices.
3. Make the iOS App Development profile "Inkling Dev Development" for `com.tobygodat.inkling.dev`
   with the "Apple Development: Toby Godat" certificate and the registered iPhones, and install it
   in `~/Library/Developer/Xcode/UserData/Provisioning Profiles`. An iPhone added later needs the
   profile regenerated and a new build. A development build needs Developer Mode on the iPhone, and
   its push notifications would use the sandbox environment.

## TestFlight from the cloud

The TestFlight workflow (`.github/workflows/testflight.yml`) runs `apple/testflight.sh` on a GitHub
macOS runner, so a build of the native app reaches the iPhone with the Mac closed. Run it from the
Actions tab (TestFlight, Run workflow, pick a branch), or from a thread with
`gh api -X POST repos/tobygodat/inkling/actions/workflows/testflight.yml/dispatches -f ref=<branch>`.
The repo is public, so its macOS minutes are free. The build shows in the TestFlight app on the
iPhone a few minutes after the run, once App Store Connect has processed it.

It ships the native app as Inkling (`com.tobygodat.inkling`), the App Store Connect app
`ios/testflight.sh` uploads the GPUI app to (Toby's choice, 2026-12-01), so it replaces the GPUI
app on the iPhone and starts with that app's sandbox, whose data the native app doesn't read. An
upload from either script installs as the newest build. Over-the-air builds
(`com.tobygodat.inkling.dev`) stay beside it.

The archive is unsigned and only the export signs, with the cloud-managed distribution
certificate, so no certificate or profile is stored anywhere. A runner that signed the archive
would make a new Apple Development certificate each run and leave it orphaned. Only an API key
with the Admin role may use the cloud-managed certificate; the key `ios/testflight.sh` uploads
with fails with `Cloud signing permission error`, so the workflow has its own.

One-time setup, in a browser:

1. App Store Connect already has the Inkling app (`com.tobygodat.inkling`) from `ios/testflight.sh`.
2. In its TestFlight tab, add an internal testing group with yourself in it and automatic
   distribution on, so each processed build goes to the iPhone without a click.
3. Under Users and Access, Integrations, App Store Connect API, Team Keys, generate a key with
   **Admin** access. Download the .p8 (Apple offers it once) and note the Key ID and the Issuer ID
   above the table.
4. In GitHub, under the repo's Settings, Secrets and variables, Actions, add three repository
   secrets: `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID`, and `APP_STORE_CONNECT_KEY`
   holding the .p8 file: its whole text, the file in base64, or only the long string between its
   BEGIN and END lines
   (`gh secret set APP_STORE_CONNECT_KEY -R tobygodat/inkling < AuthKey_<id>.p8` does the last one).
   Then delete the downloaded .p8, or keep it only in a password manager.

The secrets reach only a run someone with write access starts; a pull request's run archives
unsigned and never sees them. Apple's Free Apps agreement must be active, as it already is for
`ios/testflight.sh`.

## Gaps

- **The end handle under the edit menu.** UIKit shows the menu just under the selection. A drag
  that starts on the end handle's knob there can stop after a few points: the touch began inside
  the menu's own window, UIKit closes the menu when a drag begins, and iOS then starts the touch
  again. A drag on the start handle, or on the end handle once the menu is closed, goes through.
  It needs a real iPhone to say how often a finger hits it.
- **No scroll while a handle is dragged.** Dragging a handle to the page's edge does not scroll
  the page. Lift, scroll, and drag again.
- **The menu after Select All.** UIKit closes its menu when the selection changes and does not
  open it for the new one. A tap inside the selection opens it.
- **Marked text and dictation on the live page** are untested. The Simulator's English keyboard
  makes neither. The Mac proof covers marked text in the same editor.
- **The kit's own Paste.** The Paste in the kit's long-press menu, in the ask field, the key
  fields and the feedback field, still reads the pasteboard without consent, so it pastes only
  what Inkling copied. Text from another app goes through the Paste control above the keyboard.
  Removing the kit's item needs a kit option.
- **VoiceOver's actions on GPUI's elements.** An element does not implement
  `accessibilityActivate`, `accessibilityScroll` or custom actions, so a double tap in VoiceOver
  taps the element's centre, which GPUI takes as a finger's tap. VoiceOver cannot scroll the page
  or a book by three-finger swipe, and the page's unfocused element reads its whole source as one
  value rather than by line. Only the Simulator's snapshots have read the tree; VoiceOver itself
  needs a device run.
- **Views with no role.** GPUI gives a node only to an element with an id and a role. The
  header's controls and the kit's ghost, footer and primary buttons have one; other tappable rows
  (the library's books, the documents list, the review's changes and chips, and the Appearance
  sheet's tones, fonts and sliders) do not yet.
- **The masked key is readable by accessibility while it has focus.** Unfocused, it is a password
  input and its element has no value. Focused, it is the text input view, which answers UIKit's
  `textInRange:` with the document's real text, and the accessibility tree reads it back, so the
  key field's value is visible there (and to VoiceOver) while the field shows dots. The bridge needs to know a field
  is masked (`isSecureTextEntry`), which `TextInputConfiguration` does not carry yet.
- **The feedback link field is under the keyboard while it has focus.** The key screen does not
  scroll a focused field into view, so the link is pasted with the Paste control above the
  keyboard without the field in sight. Return saves it and puts the keyboard away.
- **The Paste control shows for every input**, also when the clipboard holds nothing to paste,
  where iOS dims it. It takes 52 pt above the keyboard.
- **No Ideas action.** The phone reference shows a fourth quick action, Ideas. The core has no
  such ask yet, so the phone shows the Mac's three.
- **Keyboard state.** The views know focus, not the keyboard. Done shows while the page or the ask
  field has focus. The page is not focused at launch, so the keyboard comes up on the first tap.
- **Loupe.** A long press moves the page's caret to the finger. Whether UIKit shows its loupe
  over it is unproved: the Simulator's capture may wait for the hold to end.
- **Text changes of the same length** (for example accepting a same-length AI change) do not tell
  the keyboard that the text changed, only that the selection did, because the bridge compares
  length, selection and marked range rather than content.
- **Dictation** cannot be tested on the Simulator. From the code: dictation goes through
  `insertText:` and `replaceRange:withText:` against the real document, plus UIKit's dictation
  placeholder calls, which the view does not implement (`insertDictationResultPlaceholder`,
  `removeDictationResultPlaceholder:willInsertResult:`). UIKit treats those as optional, so
  dictated text should land, but without the placeholder while it is being recognised. That needs
  a device to confirm.
- **Hardware keyboards** still go through gpui-mobile's existing key-event path, unchanged.

