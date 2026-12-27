# Inkling

A writing and reading app for Mac and iPhone, built for one person, Toby. Make the best version of it you can: change any design, structure or test that stands in the way, and say why in the PR.

The app being built is in `blood/` on `blood-main`. Read `blood/PORTING.md` before writing Blood. The shipping Swift, Rust and TypeScript app is in `apple/`, `core/`, `books/`, `sync/`, `mcp/`, `ffi/` and `server/`, on `main`.

Work is tracked in Linear, team `TOB`, project Inkling. Research is in Notion, `eudaimonia/projects/inkling`. Older comments cite ADRs, `DESIGN.md` and `PRODUCT.md`; read one with `git show c7c4a61^:<path>` for history, not as a requirement.

## Commands

Prepend Homebrew rustup first: `export PATH=/opt/homebrew/opt/rustup/bin:$PATH`

- Blood: from `blood/`, `blood pkg fetch && blood check && blood lint && ./test.sh`, then `./build.sh mac|sim|device`. PRs go to `blood-main`. Every push there that passes CI installs itself on Toby's Mac and iPhone page as Inkling Blood.
- Rust: `books/fetch-fixtures.sh && cargo test --workspace && cargo clippy --workspace --all-targets --all-features -- -D warnings`. Blood PRs don't run these in CI, so run them when you change Rust.
- Swift app, or `ffi/`: `apple/core.sh && swift test --package-path apple/InklingCore && apple/snap.sh mac`, and `apple/snap.sh iphone <udid>` (CI only compiles the iPhone journeys)
- Worker: `cd server && bun install && bun run lint && bun run check && bun run test`. CI deploys it on a push to `main`.
- Disk taken by idle worktrees' builds: `tools/clean-targets.sh` lists it, `--delete` deletes it

## Protect

- **Toby's writing and library.** `~/Library/Application Support/Inkling`, "Inkling Mac Trial", the installed apps and their Keychain items are real. Test with a temporary `INKLING_DATA_DIR`, `INKLING_FAKE_AI=1` and another bundle ID. A change to how existing data is stored needs a tested migration that loses nothing.
- **His privacy and his words.** AI changes his writing only as he has allowed. Signed out, nothing leaves the device except the requests he makes.
- **Live services and money.** Don't deploy the Worker, change its data, upload to TestFlight (`apple/testflight.sh`) or call a paid API (`core`'s `ask` example does) unless he asks. Never commit or print a key.
- **His Mac, while he uses it.** Don't take focus, move the pointer or open `Simulator.app`. Run simulators headless and delete the ones you made. Call `device_close` after a T3 Simulator session.
