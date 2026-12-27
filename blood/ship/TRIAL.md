# Try Blood in place of Inkling on Mac

Use a trusted `blood-main` checkout on Apple silicon with macOS 26+, Xcode, Python 3,
Blood, and the Developer ID used by `apple/install.sh`. Run from the repo root
as the account that owns the library. Don't use `sudo`. Leave the phone alone.

## Check first

1. Quit **Inkling** and **Inkling Blood**. Pause external writers and local agents.
2. Run `python3 blood/ship/trial.py check` in a private Terminal. Keep the output local.
3. Confirm `/Applications/Inkling.app`, `com.tobygodat.inkling.native`, Toby's Developer ID,
   and the expected counts. Check the titles unique to the beta and edits under shared IDs.
   The file count also includes differences without titles, such as settings. Resolve any
   work you need first. The trial never changes the beta library.
   To include beta-only items, run `python3 blood/ship/trial.py check --bring-beta`.
   This checks the extra space, files and IDs without writing. A damaged item or conflicting ID
   blocks the import. Identical items already in Inkling are skipped.
4. Proceed only after **Check only. Nothing changed.** The stock updater can stay on.
   It replaces `/Applications/Inkling Blood.app`, not Inkling. Investigate an unknown updater
   before proceeding. `blood/ship/install.sh --off` also takes down the phone download page.

## Switch

1. Run `python3 blood/ship/trial.py switch`. Leave both apps closed until **Blood installed**.
   This builds locally, signs, checks both designated requirements, and verifies a SHA-256
   backup before exchanging the bundles. The live library stays in `~/Library/Application Support/Inkling`.
   To add the previewed items, use `python3 blood/ship/trial.py switch --bring-beta` **instead**.
   After backup it stages a copy of Inkling with the new books, articles, pictures, active highlights,
   positions and drafts. It exchanges the whole library in one step before exchanging the apps.
   Beta settings, sign-in, sync records and history stay behind. New items can upload on the next sync.
2. Open **Inkling** from `/Applications`, not a backup. Check a known draft, reading position,
   settings, and account. Verify a provider shows its saved key without sending a request.
   Save a small test edit. Quit and reopen Inkling to check it survived.
3. For a local agent, save its original Rust `inkling-mcp --stdio` entry and executable.
   Use `~/Library/Application Support/Inkling Mac Trial/mcp.json` as the replacement entry
   in the client's configuration. Restart it. Check the startup path and a known draft locally.
   The installer checks both when a draft exists. It doesn't rewrite third-party config.
   Keep any separate beta entry pointed explicitly at the absolute `Inkling Blood` path.
   Both servers default to **Inkling**, regardless of the app's plist.

## Update to a newer Blood build

The app is closed only while files are copied: the build is made and signed beforehand.

1. `python3 blood/ship/trial.py prepare FOLDER` builds the checked-out commit, signs it and writes
   its checksums. It needs a checkout without local changes, and doesn't touch the app or library.
2. Quit both apps and stop the agent. `python3 blood/ship/trial.py update FOLDER --check` changes nothing.
3. `python3 blood/ship/trial.py update FOLDER` makes a checked backup of the library, recordings and
   settings in `~/Library/Application Support/Inkling Mac Update`, then swaps the app. The library
   isn't touched, nor is `Inkling Mac Trial`. A local agent can use the new `mcp.json` there.
4. Open Inkling. A few seconds later it reads saved articles again, one at a time, to recover code,
   tables, formulas and diagrams. Quitting part way is safe. It goes on at the next launch.
5. Quit, then `python3 blood/ship/trial.py check` counts what of the backup is missing or changed.

To undo, quit both apps and run one of these. Each first saves the present library in the update's folder.

| Command | App you get | Library |
| --- | --- | --- |
| `trial.py undo` | the Blood build from before the update | everything since the update stays |
| `trial.py back` | the original Swift app | the same |
| `trial.py undo --restore` | the Blood build from before the update | as it was before the update |

**Never put an older app back by hand after an update.** Highlights keep their places in the text an
article had first. An older app doesn't know that, and draws some of them over other words. Nor does it
see a reading place still in `library/places.log`, where the app leaves one if it is killed. So `undo`
and `back` put such places in the index, give each article its first text again and move its reading
place to the same line. They check the result on a copy before swapping it in. Highlights on words that
only the newer text has can't be shown there. They stay in `library/unsent/`, and are drawn again after
another update. Pictures an article gained since aren't shown there either. After another update the app
asks the article's site for them again when it is opened.

If `undo` or `back` was cut short, run it again. After either, the backup is in `Inkling Update Archive …`.
After `undo`, the original app is still one `back` away.

## Go back

1. Quit both apps and stop the agent. Choose **one** command:
   - `python3 blood/ship/trial.py back` swaps the original app back. **It keeps all current files and preferences.**
   - Only to recover the old files too, run `python3 blood/ship/trial.py back --restore`.
     This checks the backup and saves current work under `recovery-*/after` before restoring.
     It doesn't undo server changes. Stay offline until you've compared any unsynced edits.
2. Wait for **Original app in place**. Keep the printed archive. Restore the Rust agent entry.
   Reopen Inkling and check the test edit (or the original text after an explicit restore).

If interrupted, keep both apps closed. Run `back` if the trial folder exists.
If the library exchange finished, `back` keeps the additions even if the app exchange didn't finish.
`back --restore` returns to the local library from before the import. Both leave the beta copies intact.
The app exchange is atomic. Before that folder exists, the original app hasn't moved.
If a **restore** stopped, retry `back --restore` before launching either app.
If checksums fail, stop and inspect the copies. Don't reinstall over them.
The private trial folder contains `before/` with the entire library, sibling `InklingVoices`
and `InklingBookAudio` if present, app defaults, and `SHA256.json`. This is a local
rollback copy, not protection against losing the disk.

## What happens to sign-in

Both Mac apps in the trial use the same generic-password items. No sign-in is expected
just for switching. macOS can still prompt or deny access under an item's individual
Keychain permissions. Matching signatures don't prove access. The commands never read,
copy, restore, or print password values.

| Item | What carries over in both directions |
| --- | --- |
| Account | Service `com.tobygodat.inkling`, account `server-sign-in`: server, client ID, and refresh token. Access tokens don't survive quit. The next app refreshes and uses the latest saved rotation. Signing out removes the shared sign-in. If access fails or the token expired, use **Settings → Account → Sign in with Google**. |
| AI keys | Same service, accounts `claude`, `chatgpt`, and `gemini`. Changing or removing a key affects both builds. If missing, check Keychain access first, then re-enter it in **Settings → Provider**. |
| Sources | Blood uses `com.tobygodat.inkling.native.sources`, account = connection ID, for device-local Readwise, Notion, and Raindrop tokens. Swift's local source credentials are iPhone-only. No phone token moves to Mac. The Mac **Account → Readwise** connection lives on the server. Check it after sign-in before reconnecting. |

The side-by-side beta uses `com.tobygodat.inkling.blood` and `.blood.sources` instead.
If you signed in or saved keys only there, set them up in the replacement app.
