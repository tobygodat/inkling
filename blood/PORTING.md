# Working in Blood

Inkling's next version, written in Blood. The Rust, Swift and TypeScript beside it are useful to read for how something was solved. They aren't a specification: where you can do better, do.

Run `blood guide`, then the topics you need, before writing. `app/README.md` explains the app's structure and proof commands, `native/README.md` the Apple layer. [DESIGN.md](DESIGN.md) says how the iPhone app looks and moves.

## Keep safe

- Networking on Apple platforms is `NSURLSession`; hashing and randomness are CommonCrypto and Security. Blood's `pkg/tls`, `pkg/http` client and `std.crypto` are unaudited. The Worker's tokens stay with `@cloudflare/workers-oauth-provider`.
- Text from books, web pages, feeds and mail is untrusted: bound every loop, depth and size, and use `std.SecureMap` for keys that come from it. A trap ends the process, so a bad file must be an error.
- Losing text without an error is the worst failure this app can have. Test readers on real files as well as fixtures: the first HTML reader matched all 39 fixtures and lost over 10% of the words on 22 of 130 real pages.
- New formats are welcome. Bring a tested migration, and keep the Swift app he still uses syncing safely until it's retired.
- Run the Mac app headless with `INKLING_SNAPSHOTS=YES` and `INKLING_FAKE_AI=1` set at run time, a temporary `INKLING_DATA_DIR` and a time limit. Either of the first two keeps it from opening a window.

## Packages

| Package | Holds |
|---|---|
| `app`, `share` | the Mac and iPhone app, the share extension |
| `native` | Objective-C runtime, Foundation, AppKit, UIKit, Keychain, HTTP |
| `core`, `books`, `sync`, `mcp` | drafts and Ask, the library, sync, the local MCP server |
| `importing`, `sources`, `feeds`, `html`, `pdftext` | getting things in: pages, services, feeds and mail, HTML, PDF |
| `markup`, `rendering`, `speech` | Markdown, and audiobook narration (`AUDIOBOOK.md`) |
| `server` | the Worker, not deployed |
| `host` | the service contracts the others share |
| `compare` | drivers that run this and the original on the same input |

## Facts that save time

- `toolchain` in `workspace.blood` pins the compiler. Any installed `blood` reads it, downloads that version beside its own and runs it, so branches on different versions build side by side. To move: `blood toolchain use X.Y.Z`, `blood pkg update`, `blood rewrite --to X.Y.Z`, and the version and checksums in `.github/actions/blood/action.yml`. A build in a generated workspace needs the pin copied into it.
- Build stores are in `~/.cache/blood/v1/ws`, not the checkout. `blood cache prune --max-gb N` trims them.
- `test.sh` runs every test in parts, side by side, and `test.sh app sync` only those packages. A second plain `blood test` in one checkout cancels the first.
- A bare struct parameter in an `extern service` is a borrow and passes a pointer. By-value C structs (`CGRect`, `NSRange`, our `Obj`) need `move`: `fn init(o: Ptr<u8>, move r: Rect)`, and `CFn<fn(move Obj) -> ()>` in a callback's type.
- Only a local package that declares `ffi` may use `std.Unsafe`, so `pkg/objc`'s class builder is refused as a dependency. `native` binds the Objective-C runtime.
- Every C symbol, selector and class goes in `ffi.symbols`, your own `@export` and `@c_fn` names too. A duplicate export passes `check` and fails at run time: `ink_complete` is the `NSURLSession` delegate's, `ink_job_complete` the app's.
- `@export("main")` is reserved. The iPhone's `main` is one line of C that calls `ink_main`.
- iPhone: `blood build PKG --emit staticlib --target ios-arm64` (or `ios-sim-arm64`), then link with `xcrun clang`. `build.sh sim|device` does this.
- `pkg/ui` has no iPhone text editor and one font per editor, which is why the UI is AppKit and UIKit.
- A slice of a `str` becomes an owned `str` with `.clone()`. `dbg` prints only with `--dev`.
- WebAssembly needs `BLOOD_WASM_LD` set to `~/.rustup/toolchains/1.99.1-aarch64-apple-darwin/lib/rustlib/aarch64-apple-darwin/bin/gcc-ld/wasm-ld`, target `wasm32-unknown-unknown`, `--emit cdylib`.
- Linux builds the same three bundles, unsigned, with the Darwin SDK from omarchy-apple-dev and librsvg (`linux.sh`). If `swift sdk list` shows nothing, an empty `~/.swiftpm` is hiding `~/.config/swiftpm`.
- `ci/mac-run.sh LANE 'COMMAND'` runs the last commit on a GitHub-hosted Mac. Everything sent there is public.

Add what you learn here only if it would have saved you ten minutes.
