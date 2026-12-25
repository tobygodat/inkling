# Does Blood's Mac app do everything Swift's does?

Yes, but for the two rows marked **missing**. Checked on 2026-12-25 by reading every file in `apple/Inkling`
that builds for macOS, and `Info.plist`, against `blood/app`. Files that hold only iPhone code are left out.
**Built** means it was missing until this check. Swift paths are under `apple/Inkling`, Blood's under `blood/app`.

Neither app has document types, URL schemes, its own services, file drops, printing, export or updates.

## App, window and menus

| Swift | Blood | |
|---|---|---|
| Window 1280 × 800, size and place kept, full screen (InklingApp.swift:41) | mac.blood:28, :36 | present |
| Closed window comes back from the Dock (system) | mac.blood:219 | present |
| App, Edit, Window, Help menus (SwiftUI's own) | mac.blood:225, writer.blood:718 | present; Blood adds Find… |
| New Document ⌘N, Save Link ⌘L, Add Book ⌘O, Sync Now ⇧⌘R (Mac/Commands.swift:16) | mac.blood:225 | present |
| ⌘L from the Library (Mac/Commands.swift:24) | main.blood:223 | **built**; it opened Add Book |
| Archive ⌘E, Bring Back ⇧⌘E, Highlight ⇧⌘H, chapters ⌘[ ⌘] (Mac/Commands.swift:33) | mac.blood:225, reader_mac.blood:49 | present; Blood adds Contents |
| Text size ⌘+ ⌘−, sections ⌘1–3 (Mac/Commands.swift:53) | mac.blood:262 | present; Blood adds Hide Sidebar |
| "Something went wrong" alert (Views/RootView.swift:59) | mac.blood:201 | **built**; errors showed only over an empty list |
| "Sync stopped" opens Account (Views/RootView.swift:115) | sidebar.blood:109 | present |
| Sidebar, list and toolbar columns (Views/RootView.swift) | sidebar.blood | different on purpose: Toby's floating panel and rail (commit 020dff3) |
| Data folder `Inkling` | build.sh | different on purpose: `Inkling Blood` until it replaces the app (build.sh) |

## Lists

| Swift | Blood | |
|---|---|---|
| Search, filters, no-results and empty words (Views/SectionView.swift) | sidebar.blood, empty.blood:11 | present; Blood adds Library filters |
| Archive and Bring Back on a row (Views/ItemList.swift) | list.blood:312 | present |
| Add Book: EPUB and PDF only, several at once (Views/RootView.swift:33) | files.blood:7, :26 | **built** |
| The chosen row changes shade in an inactive window (Views/ItemList.swift:154) | list.blood | **missing**, cosmetic |
| Delete a draft, "Document deleted" and Undo (Writer/DocumentListView.swift:46, :115) | writer.blood:89, :718 | present |
| Save Link: clipboard, errors, off when empty (Views/SaveLinkSheet.swift) | overlays.blood:158 | present |
| Save Link's spinner (Views/SaveLinkSheet.swift) | overlays.blood:142 | **built** |

## Reading and writing

| Swift | Blood | |
|---|---|---|
| Contents, Appearance, Highlights, Copy, archive (Reader/ReaderView.swift:444) | reader_mac.blood | present |
| Right-click: Highlight, Remove, Listen from here (Reader/ReaderText.swift:1284) | reader_mac.blood:326 | present |
| Title, chapter and minutes left in the toolbar (Reader/ReaderView.swift:792) | reader_layout.blood:400 | **missing**: set, but the window hides it (mac.blood:13). Toby's call, below |
| Spinner while a page is typeset (Reader/ReaderView.swift:865) | reader_load.blood | different on purpose: the last page stays (MOTION.md) |
| Links are underlined but dead | reader_mac.blood | different on purpose: links and footnotes work (commits 80b0a4f, 4c11b30) |
| A book that won't open says why (Reader/ReaderView.swift:105) | reader_layout.blood:17 | present, always "Unable to read book" |
| Saved state and word count, Retry, notices, find bar (Writer/WritingView.swift) | writer.blood:81, detail.blood:69 | present |
| Review controls over the page (Writer/WritingView.swift) | review.blood | different on purpose: in the header (commit d3e8638) |

## Settings

| Swift | Blood | |
|---|---|---|
| Seven tabs (Mac/SettingsView.swift:22) | mac.blood, mac_settings.blood:3 | present |
| Appearance, type, density, provider, key, model, library folder | mac_settings.blood, preferences.blood:220 | present |
| Archive, Highlights, Copy Quote, newsletters | mac_settings.blood:304, :498, newsletters.blood:335 | present |
| Sign in through the browser (Model/Account.swift:229) | account.blood:57 | present |
| Signing-in spinner, "Syncing…" (Views/AccountSettingsView.swift) | mac_settings.blood:363 | **built**; Swift's second sync spinner beside Sign out is left out, as "Syncing…" says it |
| Follow and Connect wait for text, and can't be pressed twice | mac_settings.blood:460, account.blood:300 | **built** |
| "Loading feeds…", and the address clears once followed | mac_settings.blood:460 | **built** |
| A Readwise token that fails can be tried again; its error has its own line | account_form.blood, mac_settings.blood:363 | **built** |

## For Toby

With the panel hidden, nothing on the Mac says which book or chapter is open or how much is left; only the
progress line does. Swift says so in its toolbar. Adding it would change the floating design, so it waits for him.
