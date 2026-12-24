# Reading on iPhone

- **Inbox → In progress** shows unfinished articles. An article's remaining time is an estimate based on its length and saved position. Tap a word above a list to switch to it, or slide a finger along the words. The filter button beside Search narrows the Inbox to unread articles, short ones or the sites you pick, and each filter stays above the list as a chip until you tap it away.
- Tap **Search** in Inbox, Library or Writing. Draft search includes titles and excerpts. Returning from a result keeps the query. Close search to bring back the tabs.
- Tap the portrait beside a tab title to open **Profile**. Swipe back to return to the same page. Hold the portrait for pinning and, when signed in, **Sync Now**. In Profile, tap the camera badge to choose, change or remove a photo.
- The tabs start with **Inbox**, **Library**, **Writing** and **Appearance**. In **Profile → Tabs & haptics**, choose up to three shortcuts including Appearance, show or hide labels and adjust feedback. The haptic setting covers tab changes, opening articles, books and drafts, and adjustments to reading controls.
- **Appearance** separates the app’s light or dark appearance from the paper for each page. Reading and writing follow the iPhone’s text size. The size controls adjust the saved base size and display the actual point size on this phone. Swipe up in the reader’s sheet to reach the progress options.
- **Tap the reading position** for time spent on that title, progress, the original article link and highlights. Tap a highlight to return to it. Archive an article here without marking it finished, or choose **Finish & archive** at the end. An accidental archive from Inbox has an **Undo** action. Archived articles also offer **Bring back to Inbox** in the reader.
- **Profile → Reading activity** shows a rolling seven-day window. Touch or slide across the chart to inspect a day. Tap a title to reopen it. Long-press Reading activity in Profile to pin it to the tab bar. The streak counts consecutive days that meet the current goal, or at least one minute each when the goal is off. Yesterday’s streak stays active while today is in progress. Changing the goal recalculates the streak for past days and keeps all recorded reading time.
- **Ask** is the round button in the middle of the tabs, on every screen. In an article or a book it opens with shortcuts to summarize the article or current chapter and recap what came before the first visible line. In a draft it offers to fix the grammar, find a word or draft the next line. Select words for **Explain** or **Ask**. The + adds books and articles to the question. The keyboard stays hidden until you tap the field. The × clears the question. The down arrow closes Ask and keeps your draft.

## Listening on Mac and iPhone

Use **Listen** in a book or article to start at the current line. Select text and choose **Listen** to start at a particular word. Skip ahead or back, pause, or scroll away to look something up. Choose **Follow** to return to the spoken passage.

On iPhone, hold **Listen** for **Voice and speed** or tap the speed while listening. On Mac, click the waveform. The system voice works immediately. **Download English voices** fetches about 95 MB once from Hugging Face and selects Heart. You can also choose Michael, Bella, Sarah, Fenrir or Inkling, a blend of Heart and Bella. Speed ranges from 0.75× to 2×.

The default is a single narrator. Inkling varies the pace and spacing for dialogue, paragraph breaks and nearby cues. The English voices also respond to short passages in italics or bold.

- **Voice design** lets you adjust warmth, brightness and character. Hear a sample, then choose **Use voice**. Give the design a name to keep it in **Saved voices**. **Reset** restores the original sound and keeps named designs.
- **Character voices** switches on a cast for just this book. Assign a voice to a name or let Inkling choose. The narrator reads dialogue tags and lines without a clear speaker. Attribution works best with explicit English tags such as “said Finn.”
- **Pronunciations** applies across this device’s library, including with the system voice. Enter a whole word or phrase under **As written**, enter a sound spelling under **Say it like**, and listen before saving. For example, use *Caoimhe* and *Keeva*. Select a saved entry to edit it. The page and your highlights keep the original spelling.
- **Book audio** prepares a book or article locally while connected to power. Pause to keep progress, resume later or cancel to delete the partial copy. Finished sections play automatically, even while the rest is waiting. Changing speed keeps the recording. Changes to the text, narrator, cast or pronunciations can require a new copy. Non-Latin passages use the system voice during playback.

Keep Inkling running on an awake Mac. On iPhone, keeping the reader app open is the most reliable way to finish. iOS decides when to grant background time. Preparation saves its place separately from your bookmark and yields to listening, Low Power Mode, heat and low storage. Allow about 173 MB per hour. Inkling caps prepared audio at 4 GiB across books and reserves 2 GiB of disk space.

Listening keeps text, voice settings and audio on this device. Only the fixed voice pack needs a download. **Remove downloaded voices** asks before deleting the model and prepared audio. It keeps saved designs, casts and pronunciations.

### Silent offline checks

After `apple/core.sh`, set `INKLING_KOKORO_FIXTURES` to a folder containing just the six public files named in `NarrationEngine.swift`. The tests verify the pinned pack and synthesize and decode real audio without system playback. The full charging journeys use isolated copies of the pack.

```sh
swift test --package-path apple/InklingCore
apple/snap.sh mac 'listeningFollowsThePassage()' 'offlineListening()' 'voiceControls()' 'sameCastAfterSeekingAndReflow()' 'longFormSeekingPreservesWordsAndStress()' 'audiobookRendering()'
apple/snap.sh iphone "$UDID" testListeningFollowsThePassage testAudiobookSettings testChargingBook
```

## Sources and Library

Tap the portrait in the top left, then **Sources**. Tap a connected source to browse its saved and archived items, search by title or author, and filter by tag or collection. The sliders let you change where future saves go and turn **Update on open** on or off.

**Readwise & Kindle** asks for a [Readwise access token](https://readwise.io/access_token). Review the destination and tap **Connect & import** to start. The first import requests the full [Reader list](https://readwise.io/reader_api) and [Readwise highlight export](https://readwise.io/api_deets). Archived items stay archived. A new copy gets the reading position Reader supplies. Existing copies retain their text, reading position, highlights and filing.

Open **Profile → Highlights** for imported passages and notes, including Kindle highlights. If the saved text contains exactly one match, tap the quote to jump there. Passages without a matching copy remain available offline. A Kindle highlight does not include the book itself. Imported notes stay separate from highlights made in Inkling, so the existing export cannot send them back to Readwise.

After setup, Inkling checks connected sources when you open the app. It skips repeat foreground checks within 30 seconds. Pull down on a list or use **Refresh** in Sources for an immediate check. **Stop** keeps items already saved. Interrupted Reader imports resume from the last complete page. A manual refresh retries individual missing documents. Reader may withhold a file, and some publishers require a browser login. Direct imports accept public downloads up to 25 MiB and authenticated API responses up to 64 MiB.

**Send progress to Reader** is off by default. If you enable it, a refresh also sends changed reading positions for articles and EPUBs. PDF progress stays in Inkling. The separate **Profile → Account & Feeds** Readwise connection still uses your Inkling server to receive new books and export highlights you make in Inkling.

| To bring in | Choose in Sources |
| --- | --- |
| A LessWrong author, topic or reading list | **LessWrong** and choose Curated, Frontpage, Author or Topic |
| A public Substack publication | **Substack** and enter its publication name or web address |
| A blog or news site | **RSS & Atom** and enter the site or feed link |
| A newsletter | **Email newsletters** to copy the address for your signed-in Inkling account |
| Notion articles | **Notion** with a [connection](https://www.notion.so/my-integrations) that can read the database and a link to the database. Inkling saves the web articles those records link to. |
| Raindrop.io saves | **Raindrop.io** with a personal token from [Integrations](https://app.raindrop.io/settings/integrations) |
| Instapaper, Pocket, Raindrop or browser bookmarks | **Instapaper & bookmarks** for a one-time CSV, HTML or URL-list import. Check the count and sample titles before confirming. Each file can contain up to 20,000 links and 25 MiB. |
| EPUBs and PDFs | **Books & PDFs** to choose files from the iPhone, iCloud Drive or another provider enabled in Files, including Google Drive |

**By type** files articles in Inbox and books in Library. Choose **Inbox** or **Library** to override it per source. **Where saves go** controls shared links, files, account feeds and email newsletters. Imported feed posts appear under **Inbox → Feeds** and email issues under **Inbox → Newsletters** unless routed to Library.

In **Library**, **All** includes active items, **Reading** shows items in progress, **Finished** shows completed items, and **Archived** keeps items you set aside. Long-press a book or tap its reading position to finish it or archive it independently. **Bring Back** restores it with its position. **Profile → Archive** still shows the full archive.

### Connection privacy

The Sources controls store access tokens in this iPhone’s Keychain. Inkling sends each token only to that provider. Public article and image requests use a separate request without the token. Downloads can contact publishers and their image hosts. The source list, sync checkpoints, imported notebooks and filing preferences stay on this device. When Inkling account sync is enabled, saved copies can sync to your account. Disconnecting removes the source and its local token and keeps downloaded copies and highlights.

## Article pictures and notes

Each row starts with its site’s icon or its book’s cover, or an initial when there is neither. An article’s own pictures are in the article. When you open Inkling it asks the sites of articles saved without an icon for theirs, once per article, and for the text of any that only kept a loading page. Your place, highlights, dates and order stay as they are. Long-press a saved web article, including one in the archive, and choose **Restore images and notes** to retry missing artwork. This can contact the publisher and its image hosts. The article stays in its current section and keeps its position.

Restore uses the saved HTML when available. It can recover an empty LessWrong placeholder or restore missing notes when the prose still matches exactly. If the article has highlights, Restore leaves the text alone so the highlights keep pointing to the same words.

Tap a raised number to see the saved note on the current paper. Tap a web link in the article or note for an excerpt. **Open** follows the link outside Inkling. **Save** adds it to Inbox without moving the article you were reading. The back arrow retraces links within the sheet. Close it to return to your place. For an interactive chart, a discussion or a page that requires sign-in, tap the reading position and choose **Open original**.

Previews use a saved copy when available. Otherwise Inkling fetches the page you tapped without sending saved cookies or credentials. It parses the publisher’s HTML without running scripts or asking an AI provider. Previewing a link leaves the library and reading history alone. The timer pauses while the sheet is open.

## Color and navigation

Ink blue marks selection and amber marks reading progress. Ask is gray. Each accent has a light and dark version in [Palette](Inkling/Design/Palette.swift), chosen for the paper behind the control. The text, paper and change colors come from the [shared appearance settings](../core/src/appearance.rs). Red and green stay reserved for changes to writing. Labels, symbols, checkmarks and the tab indicator also distinguish states without color.

One line sits above the tabs. It marks the current tab in blue, shows how far you've read in amber, and turns gray as the top edge of Ask. The words above a list sit on a line of their own with the same mark. Reading folds the bars down to it. A drag along the tabs carries the mark, and a tab tap changes the mark and page together. The title, portrait and list actions share one row. The portrait and tab buttons keep at least 44 pt of touch area.

Tapping a row carries its title into the page. Going back brings it home. [PageStage](Inkling/Views/PageStage.swift) moves the page from a single number, [PageTravel](Inkling/Model/PageTravel.swift), so a swipe back can start anywhere on the page and be turned round partway. Reduce Motion crossfades instead.

Sizes, gaps, corners and speeds come from [Design](Inkling/Design): `TypeSize`, `Space`, `Corner`, `Opacity` and `InklingMotion`. Nothing bounces. `repo_invariants` fails on a raw value in an iPhone view and names the ones to use.

## What stays local

The system photo picker shares only the image you choose. Inkling saves a small, centered thumbnail in `profile-photo.jpg` on this device. Inkling account sync excludes it. Removing the thumbnail leaves the original in Photos.

The phone keeps daily elapsed time by library ID and finished IDs in `reading-activity.json` beside the local library. This file is outside account sync. The timer counts a ready reader in the foreground, pauses behind other tabs and sheets, and stops after two minutes without interaction. It checkpoints every 15 seconds and on exit. The monotonic clock measures time and the local calendar assigns it to days. Finishes and weekly totals count distinct titles.

A reading shortcut sends a request only when invoked, using the configured AI provider. The cited text is capped at twelve excerpts of up to 2,000 UTF-16 units each. Long texts include the opening, intermediate excerpts and the end of the allowed range. The answer header marks sampled requests. Explaining a selection can include up to 4,000 additional UTF-16 units of nearby context. A recap cuts off the text before sampling and bypasses general library search. Source limits cannot prevent a model from using outside knowledge.

## Sharing to Inkling

In Safari or another app, choose **Share → Inkling Dev → Save to Inbox**, then open **Inkling Dev**. If you routed shared links to Library, the button reads **Save to Library**. Each build has its own queue. The share sheet uses the name of the installed build.

The extension accepts a single HTTP(S) address or text containing one. **Link queued** means the address is in the shared App Group. Inkling downloads the article for offline reading when you open the app. Failed downloads stay queued in Inbox with a reason and controls to retry, copy or remove the link. Resharing a URL reuses the article and preserves its reading position and highlights. Pages requiring a browser login may be unavailable.

### Device signing

The host and its iOS share extension need the same [registered App Group](https://developer.apple.com/documentation/xcode/configuring-app-groups). Use the row for the build being signed.

| Build | App identifier | Extension identifier | App Group |
| --- | --- | --- | --- |
| Xcode | `com.tobygodat.inkling.native` | `com.tobygodat.inkling.native.share` | `group.com.tobygodat.inkling.native` |
| Inkling Dev (USB or OTA) | `com.tobygodat.inkling.dev` | `com.tobygodat.inkling.dev.share` | `group.com.tobygodat.inkling.dev` |
| TestFlight | `com.tobygodat.inkling` | `com.tobygodat.inkling.share` | `group.com.tobygodat.inkling` |

Inkling Dev has App Groups enabled on both App IDs. When renewing profiles, include the same devices and certificate in each pair. The manual OTA export uses `Inkling Dev Development` and `Inkling Dev Share Development`. Ad hoc exports use `Inkling Dev Ad Hoc` and `Inkling Dev Share Ad Hoc`.

To verify a Dev install, compare `bundleVersion` with the exported build and check that `appGroupIdentifiers` contains `group.com.tobygodat.inkling.dev`.

```sh
xcrun devicectl device info apps --device "$UDID" --bundle-id com.tobygodat.inkling.dev \
  --include-app-group-identifiers --json-output -
```

TestFlight requires separate setup in Apple Developer. Register its group and assign it to both production App IDs before requesting automatic distribution signing. Changing capabilities invalidates existing profiles for the affected App ID.

### Local verification

Run `apple/core.sh`, then `swift test --package-path apple/InklingCore`, `apple/snap.sh mac` and `apple/snap.sh iphone <udid>`. The phone snapshots use an isolated `.snaps` app and group named **Inkling QA** in the share sheet.

- `testReadwiseBackfillAndRefresh` and `testReadwiseResumesAnInterruptedImport` exercise setup, failure, pagination, tag filters, archive search, reading positions, quotes, notes, offline access and retry. The simulator uses fixture responses in a temporary library and an in-memory token.
- `testImportReaderBooksAndFiles`, `testFollowAndFileInLibrary`, `testOtherSourcesShareAnArticle` and `testLibraryFiltersAndArchive` cover EPUB and PDF imports, feed routing, disconnecting, cross-provider duplicates and restoring books after relaunch.
- `testReadSourceNotesAndPreview` restores artwork on an existing article and retries a failed preview. It follows a link in a definition, opens the browser, returns to the same definition and checks the reading position. It also saves a margin note’s source, previews it offline and verifies both articles after relaunch.
- `testReceiveSharedArticle` opens the iOS share sheet in a separate app. A loopback page fails to download until the test relaunches Inkling and retries. The test finishes and archives the article, then shares its link in plain text and checks that the saved place survives. It switches the destination to Library and checks the extension’s button and the new article’s location. The test app and page server are excluded from product builds.
- `testReadingActivityAndProgress` measures the active session before seeding previous days in a temporary test library.
- `testReadingControlsAtLargeType` checks the effective text size, Library filter spacing and tap targets. It also opens Archived at the largest accessibility text size. `testRetryUnreadableDraft` opens a damaged fixture, verifies that no editor or saved status appears, then restores it and retries.
- `testEveryScreenInLightAndDark` checks the title row, fixed tab positions, archive undo and the saved paper and margin across a relaunch. The expanded Appearance captures show switches on Sepia, Dusk and Night. `testFindHighlights` searches through an empty result set and back, then opens a passage.
- `testSlideAlongAndNarrowTheInbox` taps and slides along the words above the Inbox and turns its filters on and off. `testAMissingIconComesByItself` saves an article without its site’s icon and finds it after a relaunch, with `INKLING_FINISH_ARTICLES=1` because a headless run otherwise contacts nobody.
- `testProfileFromEveryTab` checks the portrait, title and return path on each starting tab. `testPinShortcutToTabBar` covers pinning, dragging, previewing and restoring tab preferences. For a recording, slide to the last tab and back without lifting. Check that the drag title never overlaps the page. Repeat at large text size with Account & Feeds pinned last. Its full title should stay on screen.
- `testSwipeAPageBackAndTurnItRound` swipes a page back part and all the way, from the edge and the middle, and turns an opening round before it lands. It checks the place and the list each time. `testOneLineForTabsReadingAndAsk` follows the line through the tabs, reading and Ask.
- `apple/motion.sh <udid> testPushAndPop testTabSwitchToReaderAndBack` measures repeated opens of a cached article and switches to a saved book. Check the first open and a cancelled back swipe separately in a screen recording.
- `apple/motion.sh <udid> testReadingDetailsAndAsk` measures the progress sheet and Ask in Release and checks that the reading position stays put.
