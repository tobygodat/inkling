# Inkling

Linear: team `TOB`, project Inkling. Notion: `eudaimonia/projects/inkling`.
Architectural, design, and security invariants are enforced by `core/tests/repo_invariants.rs` and `server/test/invariants.test.ts`.
Comments cite ADRs, `DESIGN.md` and `PRODUCT.md`, which were removed in `c7c4a61`. Read one with `git show c7c4a61^:<path>` (ADRs are in `docs/adr/`).

## Commands

On the Mac, prepend Homebrew rustup first: `export PATH=/opt/homebrew/opt/rustup/bin:$PATH`

- Rust workspace: `books/fetch-fixtures.sh && cargo test --workspace && cargo clippy --workspace --all-targets --all-features -- -D warnings`
- App (when `apple/` or `ffi/` UniFFI surface changes): `apple/core.sh && swift test --package-path apple/InklingCore && apple/snap.sh mac` and `apple/snap.sh iphone <udid>` (CI only compiles the iPhone journeys, so run them here)
- Worker (`server/`): `cd server && bun install && bun run lint && bun run check && bun run test` (CI deploys on push to `main`)
- Install on the Mac, without opening it: `apple/install.sh`
- Free the disk that idle worktrees' builds take: `tools/clean-targets.sh` lists it, `--delete` deletes it
- Blood (`blood/`): PRs go to `blood-main`. Every push there that passes CI installs itself on Toby's Mac and iPhone page as Inkling Blood; `blood/ship/install.sh --off` stops it
- Real-device dev OTA (`com.tobygodat.inkling.dev`, no Apple upload): `apple/ota.sh`

## Blood and the cloud

Inkling is being ported to the Blood language on `blood-main`, and will move there in full. Until the port matches, the Rust, Swift and TypeScript on `main` are the reference and the shipping app. Run work in the cloud unless it needs Toby's Mac.

- Start port work with `git fetch origin blood-main` and a branch from it, then read `blood/PORTING.md`. Merge `main` into `blood-main` after a fix lands on `main`, and port the fix.
- The cloud environment's setup script installs Blood 0.0.19, clang 20 (the Worker's WebAssembly build fails on Ubuntu's clang 18) and the Rust toolchain. When `.github/actions/blood` pins a new Blood, change the script too.
- Linux checks, from `blood/`: `blood pkg fetch && blood check && blood lint && ./test.sh core books markup sources server html feeds sync mcp host rendering`. The Worker, from `blood/server/`: `bun install --frozen-lockfile && bun run check && bun run lint && bun run test`.
- Rust checks work there too, except `pride_and_prejudice_epub`: the Wayback Machine, which has the book it needs, doesn't answer from the cloud. Pass `-- --skip pride_and_prejudice_epub`; CI runs it.
- `app`, `native`, `speech`, `pdftext`, `share` and `importing` need macOS. A PR to `blood-main` tests them on GitHub's Macs, builds both apps and uploads the Mac screenshots, so a cloud thread needs no Mac for that.
- Only these need Toby's Mac: signing and installing Inkling Blood (`blood/ship/`), and `apple/install.sh`, `apple/ota.sh` and `apple/snap.sh iphone`. TestFlight builds of the Swift app come from the TestFlight workflow, when Toby asks.

## Product & Design Restraint

- One writer (Toby), BYOK AI, optional single-owner sync; signed out, nothing leaves the device.
- The page comes first: no persistent sidebar/toolbar beside the writing column; AI never edits the draft unasked, and rejecting is as cheap as accepting.
- Red and green are reserved strictly for diff changes and their controls; destructive settings actions and sync-stopped notices stay in Ink.
- Body/titles use Source Serif 4 (or chosen reading face), UI uses Inter; body text never uses the UI face.
- Touch targets on iPhone are >=44 pt; Reduce Motion replaces spatial motion with short crossfades; nothing on the writing page moves.

## Testing & Review Judgment

- Test behavior that can break; skip tests for type guarantees, trivial logic, copy text, or impossible inputs.
- Extend an existing test or property before adding a new one. Test at the lowest layer that fails without the change; prefer `proptest` in `core/`.
- For bugs in logic, data, or parsing, write a failing test first.
- The app (`apple/`) proves visuals and flows via `apple/snap.sh`, not unit tests.
- One final check per PR after CI is green; fail only on broken "Done when" user journeys, lost data, or security holes. At most one fix round; fix 1–2 file findings directly.

## Rules

- Never take focus, move the pointer or open `Simulator.app` on Toby's Mac. Prove UI headless.
- Headless runs set `INKLING_FAKE_AI=1` and a temp `INKLING_DATA_DIR`, never touching the real Keychain or paid APIs.
- Never run `apple/testflight.sh` or `core`'s `ask` example unless Toby asks.
- Always call `device_close` after using a T3 Simulator session.
