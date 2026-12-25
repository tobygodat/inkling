# iPhone: Blood against Swift

What Swift's iPhone app does (`apple/Inkling`, the share extension, `Info.plist`) and where Blood does it. Read on 25 December 2026. Swift paths are under `apple/Inkling`, Blood paths under `blood/app`, unless they say otherwise.

**Present** was there already. **Built** was missing or wrong and is now done. **Different** names where that was decided. **Left** is still missing.

## System and share extension

| Feature | Swift | Blood | |
|---|---|---|---|
| Background audio and processing, book-audio task id, 120 Hz, portrait, app group | Info.plist | ../build.sh:40-60, from the same plist | Present |
| URL schemes, file types, permission texts, home-screen shortcuts | none | none | Present: Swift has none, and sign-in uses a session callback |
| Privacy manifest; icon in the Simulator | PrivacyInfo.xcprivacy | ../build.sh:55 | Built |
| Foreground: sync, shared links, article repair, sources every 30 s. Poll every 5 min, sync 3 s after an edit | InklingApp.swift, Model/Account.swift:19 | account.blood:316,346 | Present |
| Automatic source refresh while signed out | Model/Sources.swift | source_jobs.blood:336 | Different: app/README.md |
| Pictures in memory go on a memory warning | Views/ItemRow.swift:282 | ../native/thumbnails.blood:39 | Built |
| "Something went wrong" alert | Views/RootView.swift:59 | services.blood:191 | Built: it showed only over an empty list |
| Share: save to either place, one link, cancel, closing, error texts | ../ShareExtension/ShareViewController.swift | ../share/controller.blood | Present |
| Share: spinner, tray and tick, success haptic, large type that scrolls | the same, 60-119 | the same, 153-254 | Built |

## Tabs and lists

| Feature | Swift | Blood | |
|---|---|---|---|
| Held-tab menus, Remove from Tab Bar, Replace with…, large content viewer, tap to the top | Views/PhoneTabDock.swift:357-455 | phone_actions.blood:59-111,335 | Present |
| Pull to refresh, swipes, row menu, Undo for 6 s (20 s with VoiceOver) | Views/ItemList.swift:68-165 | archive.blood:213-272, phone_actions.blood:59 | Present |
| Filters, chips, search, empty states | Views/SectionView.swift | header.blood, narrowing.blood, empty.blood:11 | Present; "Show All" with only archived books fixed |
| Add several books at once, waiting for a running import | Views/SectionView.swift | files.blood:27 | Built: one at a time, and dropped during an import |
| Save Link spinner, long errors and large type | Views/SaveLinkSheet.swift | overlays.blood:48 | Built |
| Shared links waiting: Retry, Details, Remove | Views/SharedLinkStatus.swift | shared_inbox.blood:91 | Present; the whole reason now shows |

## Profile

| Feature | Swift | Blood | |
|---|---|---|---|
| Rows, pins, customising, Sync stopped, photo menu | Views/ProfileView.swift, ProfilePhoto.swift | profile.blood, customize.blood, portrait.blood | Present |
| The photo stays until Remove Photo | Views/ProfilePhoto.swift | portrait.blood | Built: every archive removed it when its Undo ended |
| Photo spinner and error texts | Views/ProfilePhoto.swift:159 | portrait.blood:85 | Built |
| Google sign-in errors, spinner | Model/Account.swift:227,494 | oauth.blood:16, account_form.blood:90 | Built: errors were silent |
| Follow, Connect and their opposites off while busy | Views/AccountSettingsView.swift:69 | account.blood | Left: a second press waits its turn, so none is lost |
| Feeds load when Account is pinned, "Loading feeds…" | Views/AccountSettingsView.swift:306 | shortcuts.blood:116 | Built |
| Newsletters | Views/NewslettersView.swift | newsletters.blood | Present |
| Activity: weeks, days, goal, history that can't be read | Views/ReadingActivity.swift | reader_activity.blood, catalog.blood:36 | Built: the last one, and dragging up or down on the chart scrolls |
| Activity left open past midnight | Views/ReadingActivity.swift:41 | main.blood | Left: it moves on when the app is opened again |
| Highlights: search preview, one title per item, spoken Copy Quote, search when pinned | Views/SectionView.swift:386-615 | source_form.blood:123, profile.blood | Built |
| Archive: pull to refresh | Views/ItemList.swift:68 | profile.blood:395 | Built |
| Face, Margins and Reader controls as menus with a tick; steppers that stop at their ends | Views/AppearancePanel.swift:144, Design/InklingControls.swift:282 | preferences.blood | Built |

## Sources

| Feature | Swift | Blood | |
|---|---|---|---|
| Kinds, help links, destinations, Where saves go, token storage, resuming | Views/SourcesView.swift, SourceSetup.swift | source_form.blood, source_actions.blood:3, source_jobs.blood | Present |
| Progress: Checking…, Importing…, "N checked · N new", new items as they come | Model/Sources.swift:137-314 | source_import.blood | Built |
| Setup closes once connected and the import goes on | Model/Sources.swift | source_jobs.blood | Built |
| Row: count, new, last checked | Views/SourcesView.swift | source_form.blood:65 | Built |
| Prompts and footers for each kind | Views/SourceSetup.swift:49 | source_form.blood:240 | Built |
| Bookmarks: checked on choosing, first three, "Import N links", three errors | Views/SourceSetup.swift:107-129 | source_form.blood:217, source_jobs.blood:205 | Built |
| Provider and network advice, LessWrong names | Model/Sources.swift | ../sources/source_importer.blood, source_network.blood | Built |
| Items: the shelf's rows, Saved and Archived, any number of tags | Views/SourceItems.swift:28 | source_items.blood | Built; closing search shows them all again |
| Changing a source during an import | Views/SourcesView.swift | source_settings.blood:15 | Different: app/README.md |
| Settings of a source as a sheet | Views/SourceItems.swift | source_actions.blood | Left: a pushed page with the same rows |
| Swipe right on a source's row to finish it | Views/ItemList.swift:123 | phone_actions.blood:62 | Left: it is the Back swipe there; the held menu has it |

## Reader and drafts

| Feature | Swift | Blood | |
|---|---|---|---|
| Contents, footnotes, selection menu, links, chrome, Place, details, end of text | Reader/*.swift | reader_actions.blood:124-448, reader_panels.blood:399-490 | Present |
| Spinner after 180 ms, and why a book won't open | Reader/ReaderView.swift:593,865 | reader_load.blood:419 | Built |
| Linked page: stays while saving, says if that fails, address can be selected | Reader/ReferenceSheet.swift:155-260 | reader_reference.blood:182 | Built |
| Time spent hidden when the history can't be read | Reader/ReadingDetails.swift:293 | reader_panels.blood:572 | Built |
| Draft list, Undo, Retry, status, review | Writer/*.swift | writer.blood, review_phone.blood | Present |
| Appearance in a draft | Writer/WritingView.swift | reader_panels.blood:723 | Built: the button only flipped light and dark |
| Search by title and excerpt, and its prompt | Writer/DocumentListView.swift:23 | writer_chrome.blood:47 | Built: the prompt; the search was there |
| "Asking Claude… 1 word so far" | Writer/WritingView.swift:379 | review_phone.blood:169 | Built |
| "Add key…" when an edit has no key | Writer/WritingView.swift:400 | ask.blood:188 | Different: Ask's own panel offers it (app/README.md) |
| The reason inside "Couldn’t save (…)" | Writer/WritingModel.swift:19 | writer.blood | Left to the writing-safety lane |
