# Plan an iPhone upgrade and return

The install page serves a separate app, not an update for Swift. Toby uses that one, so nothing below is
needed for it: it signs in and gets the library from the server, which `compare/fresh/fresh.mjs` proves.
This is for replacing Swift under its own identity.

Neither command here installs on a device, signs a release, contacts an account, or replaces user files.

## Rehearse with a test identity

On an Apple silicon Mac with Xcode, an iOS 26+ simulator runtime, XcodeGen, Rust with the Apple
silicon Mac and iOS simulator targets, Blood and Python 3.10+, run from the repo root:

```sh
blood/ship/iphone/rehearse.sh origin/main
```

Pass the exact Swift commit instead of `origin/main` to check a particular release. The script
builds Swift from a temporary archive and Blood from this checkout. It uses `blood/out/sim`,
so don't run another simulator build in this checkout at the same time.

The test installs Swift, Blood, then Swift on a new headless simulator without uninstalling.
All three use `com.tobygodat.inkling.bloodproof`, its Share extension and test group.
Blood uses `InklingDataFolder=Inkling`. Each launch points `INKLING_DATA_DIR` at **that install's**
`Library/Application Support/Inkling` in the disposable sandbox, with fake AI and isolated secrets.

Swift imports local demo pages, a generated EPUB and PDF, and migrates a legacy draft.
The test adds offline state, types into the Swift editor, and checks a simulated export.
It stops Blood while a loopback server holds the first queued download. It checks the link and files,
retries, edits in Blood, and opens the edited draft in Swift. It compares the index and settings by field,
all other library files by byte, and selected defaults by value. It shuts down and deletes the simulator.

This exercises **interruption after install**, not iOS losing power during package replacement.
It doesn't test production path discovery, device entitlements, Keychain access, a real extension
save, background work, or live sync. A file that survives untouched hasn't necessarily been decoded.
Use the [storage and sync drivers](../../compare/migrate/README.md) for those format checks.

## What the same identity keeps

The app container, defaults and App Group stay in place. There is no bulk converter.
These are the storage contracts in Swift `main` and Blood, not a claim about a specific phone.

| Location | Contents and compatibility |
| --- | --- |
| `Library/Application Support/Inkling/library` | `library.json` holds positions, dates and archive state. `books`, `originals`, `images`, `covers` and `highlights` hold parsed chapters, downloads, artwork, receipts and marks. Both parsers read legacy blocks as Markdown. Opening an outdated EPUB or PDF can reparse its original and remap the place. |
| `Library/Application Support/Inkling` | `documents/*.md`, `sync.json` (device, draft versions and hashes), `settings.json` (model, looks, last draft), `conversation.json`, `sources.json` (connections, checkpoints, routing and notebooks), `reading-activity.json`, `profile-photo.jpg`. Swift moves a root `draft.md` on open. Don't rely on the Blood app to run that migration. |
| App defaults | Appearance, reader controls, margins, progress, matching paper, shortcuts, labels, haptics and daily goal. See [shared names](../../compare/migrate/names/README.md). |
| App Group | `PendingArticles/<URL hash>.link` and `sharedLinksGoToLibrary`. The extension queues a URL. The foreground app imports it. |
| Keychain | Generic passwords under `com.tobygodat.inkling`: `claude`, `chatgpt`, `gemini`, `server-sign-in` (server, client ID, refresh token). Access tokens are transient. A refresh may rotate the saved token. Sign-out or key removal affects both versions. |
| Source credentials | `<bundle ID>.sources`, account = connection ID. Readwise, Notion and Raindrop tokens use `WhenUnlockedThisDeviceOnly`. Keep a way to reconnect. The account's server-side Readwise connection is separate. |
| Blood downloads | Shipping-mode Blood puts `InklingVoices` and `InklingBookAudio/v1` beside `Inkling` in Application Support. The model and prepared audio are excluded from backup. Swift `main` lacks this new audio store. Plan to download or render again. |

## Before any device switch

1. Identify the icon, channel, build and authoritative library. Keep unique beta work separate.
   `com.tobygodat.inkling.dev` (Inkling Dev) and `com.tobygodat.inkling` (TestFlight)
   are distinct. Neither can inherit `com.tobygodat.inkling.blood` files by installing an update.
2. Verify recent edits after closing and reopening Swift. Finish queued shares. Check sync if already
   enabled. Don't sign in to an empty beta to test it against a real account: it can sync immediately.
3. Make an [encrypted Finder backup](https://support.apple.com/en-us/108353).
   Keep the password, verify the date and lock, then [archive the backup](https://support.apple.com/en-us/108809).
   This is whole-device recovery, not a verified restore of Inkling. Don't rely on it for the app
   binary, device-bound tokens, excluded audio downloads, or undoing server changes.
4. For a development install, if Xcode offers **Devices and Simulators → Installed Apps → Download
   Container**, save the closed app's `.xcappdata` to private encrypted storage. Check the export,
   make a second copy, then check that copy against the first digest:

   ```sh
   python3 -B blood/ship/phone_backup.py /private/path/Before.xcappdata
   python3 -B blood/ship/phone_backup.py /private/path/Copy.xcappdata --expect FIRST_DIGEST
   ```

   Compare item, highlight and draft counts with Swift. Investigate every draft difference.
   The check compares Markdown against local `sync.json` receipts, not the server.
   It hashes relative paths and file bytes, not permissions, timestamps or empty directories.
   It requires a Dev preferences plist and rejects unsupported structures, including a leftover
   `draft.md`, orphaned books, missing referenced files and links. A refusal doesn't prove damage.
   It never repairs files. Keep the original export intact. Don't assume it contains the App Group
   or Keychain. Prove restore on a disposable target before relying on the export.
5. If export isn't available, especially with TestFlight, **stop**. For irreplaceable local data,
   first arrange a reviewed same-channel Swift export and test its restore, or stay on Swift.
   Sync isn't a backup. It omits local settings, reading history, Ask conversations, source state,
   the profile photo, credentials and pending shares.

## Release and return gates

Require owner approval, a signed rehearsal with disposable data, and a Swift return build before
replacing anything. Reserve increasing build numbers for Blood and the Swift return. Disable
TestFlight automatic updates. Don't rely on an older beta remaining available or preserving new
fields. In particular, Swift before `228ca214` drops highlight removal records when rewriting marks.

Match the channel, team, application identifier prefix, bundle ID, default Keychain access group,
`group.<bundle ID>` and `<bundle ID>.share` on both builds. Check both signed products and profiles.
Require the Blood folder `Inkling`, snapshots off, and background task `<bundle ID>.book-audio`.
The side-by-side updater and its checker target `.blood` only. They cannot deliver this replacement.

After an authorized install, check offline first. Compare counts, latest draft, place, highlight,
preferences and saved-key indicator. Save a test edit and reopen. Reconnect only after the local
checks pass. Check sign-in, sync, sources and Share. Never paste secrets into a report.

If anything is missing or the install stops, stay offline, stop writing, and don't delete the app.
Preserve a second snapshot of current work. Identify the installed build. Return by updating
**the app only** with compatible Swift over the same container. Verify Blood edits and new imports
before reconnecting. Restoring the earlier files instead can erase later edits and won't rewind
the server. Treat any restore as a separate owner decision.
