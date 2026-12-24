# Inkling in Blood

Toby asked on 2026-12-22 for all of Inkling to be rewritten in Blood. The port lives here, beside
the Rust, Swift and TypeScript, which stay as the reference and the shipping app until it matches.

## Goal

The same app, not a new design: same behaviour, same files on disk, same server API, same look.
Inkling's own code is Blood. Three small exceptions, each as small as it can be:

- C or a linker flag where Blood 0.0.19 can't express it (`image_info.c`, the iPhone's `main`).
- The Worker's JavaScript shim, which holds the Cloudflare bindings and the existing audited
  `@cloudflare/workers-oauth-provider`. Token issuing and checking are not rewritten.
- Apple's frameworks, called through the Objective-C runtime. UI is AppKit and UIKit: no `pkg/ui`.
  It has no iPhone text editor and one font per editor.

Networking on Apple platforms is `NSURLSession`, and hashing and randomness are CommonCrypto and
Security. Never use Blood's `pkg/tls`, `pkg/http` client or `std.crypto` for them: they are unaudited.

## Packages

| Package | Ports | May depend on |
|---|---|---|
| `host` | service contracts only (`Http`, `Secrets`) | nothing |
| `core` | `core/` | `host` |
| `books` | `books/` | `host` |
| `markup` | `LiveMarkdown.swift`, `Rendered.swift` without the views | nothing |
| `sources` | `apple/InklingCore/Sources` without `InklingFFI.swift` | `host`, later `books` |
| `native` | Objective-C runtime, Foundation, AppKit, UIKit, Keychain, HTTP, `apple/Inkling/Design` | `host` |
| `html` | the HTML parser and article extraction behind `books/src/article.rs` | nothing |
| `pdftext` | the PDF reading behind `books/src/pdf.rs` | nothing |
| `feeds` | feed and mail parsing for `server` | nothing |
| `server` | `server/` | `feeds` |
| `sync` | `sync/` | `host`, `core`, `books` |
| `speech`, `rendering` | audiobook narration, see `AUDIOBOOK.md` | `host`, `native`, `books` |
| `app` | `apple/Inkling`, `apple/Snapshots` | everything but `server` |
| later | `mcp`, the share extension | |

`host` is shared. If you need it changed, make the smallest change and say so in your report.

## Working rules

- Run `blood guide`, then read the topics you need, before writing. Skill: `~/.blood` has the
  toolchain; `export PATH="$HOME/.blood/bin:$PATH"`. Blood is 0.0.19 and pinned; don't update it.
- The original source is the specification, including its comments and tests. Read all of it for
  your part, port every test, and keep the reasons in comments worth keeping. No stubs, no `TODO`
  behaviour, no silently dropped case. Something you can't port goes in your report with the evidence.
- Prove equality against the original, not only with ported tests. Write a small driver that runs
  the original and the port on the same random and fixture input and counts mismatches. Rust can link
  a Blood `staticlib` (`@export` functions taking and filling byte slices). Keep drivers in `blood/compare/<lane>/`.
- Before you finish: `blood check`, `blood/test.sh` and `blood lint` from `blood/` all pass, with output shown.
  `test.sh` runs every test in parts, side by side. A second plain `blood test` in one checkout cancels the first.
- Port the algorithm, including the parts that live in a Rust crate we depend on, not an
  approximation that passes the fixtures. Compare on real files as well as generated ones: the first
  HTML reader matched all 39 fixtures and lost over 10% of the words on 22 of 130 real pages. Losing
  text without an error is the worst failure this app can have.
- Edit only your package, `blood/compare/<lane>/`, and one line in `workspace.blood` if you add a
  package. Never edit files outside `blood/`.
- Commit on your worktree's branch as you go. Never push (`ci/mac-run.sh` pushes its own work branch), open a PR, deploy, run `wrangler` against
  the real account, run `apple/testflight.sh`, `apple/ota.sh` or `apple/install.sh`, or touch `main`.
- Never read or write the real Keychain, `~/Library` data of Inkling, or call a paid API. Tests use
  fakes and temp folders. Never take focus, move the pointer or open `Simulator.app` on this Mac.
  Any headless run of the Mac app sets `INKLING_SNAPSHOTS=YES` and `INKLING_FAKE_AI=1` at run time,
  either of which keeps it from opening a window, and runs under a time limit.
- Text from books, web pages, feeds and mail is untrusted: bound every loop, depth and size, and
  use `std.SecureMap` for keys that come from it. A trap ends the process, so a bad file must be an error.
- The Mac is shared by about ten agents. Don't run builds in parallel with yourself.

## What we learned about Blood 0.0.19

- A bare struct parameter in an `extern service` is a borrow and passes a pointer. By-value C
  structs (`CGRect`, `NSRange`) need `move`: `fn init(o: Ptr<u8>, move r: Rect)`.
- Only a local package that declares `ffi` may use `std.Unsafe`, so `pkg/objc`'s class builder is
  refused as a dependency. `native` binds the Objective-C runtime; use its helpers, see `native/README.md`.
- `@objc` calls crash as unrecognized selectors unless the image has `__objc_imageinfo`, which this
  release leaves out. `native/image_info.c` supplies it and must be referenced to be linked.
- Every C symbol, selector and class goes in `ffi.symbols`, your own `@export` and `@c_fn` names too.
- `@export("main")` is reserved. The iPhone's `main` is one line of C that calls `ink_main`.
- iPhone: `blood build PKG --emit staticlib --target ios-arm64` (or `ios-sim-arm64`), then link with
  `xcrun clang`. `build.sh sim|device` does this.
- Linux builds the same three bundles, unsigned: `build.sh` sources `linux.sh`, which uses the Darwin
  SDK from omarchy-apple-dev, `llvm-libtool-darwin` and `bwrap`. If `swift sdk list` shows nothing, an
  empty `~/.swiftpm` is hiding `~/.config/swiftpm`. Run `blood pkg fetch` once in a new checkout.
  Tests that call Apple frameworks (`native`, `pdftext`), and running the app, need macOS: commit, then
  `blood/ci/mac-run.sh LANE 'COMMAND'` runs the command on a GitHub-hosted Mac and brings back its log
  and what it left in `$OUT`. Toby's own Mac is off. Everything sent there is public.
- On Linux `blood test host` fails to link (`__blood_heap_allocs: TLS definition`), a Blood bug.
  The Rust toolchain is in `~/.cargo/bin`, and `wasm-ld` in the 1.99.1 toolchain's `gcc-ld` folder.
- WebAssembly needs `BLOOD_WASM_LD` set to
  `~/.rustup/toolchains/1.99.1-aarch64-apple-darwin/lib/rustlib/aarch64-apple-darwin/bin/gcc-ld/wasm-ld`,
  target `wasm32-unknown-unknown`, `--emit cdylib`.
- A slice of a `str` becomes an owned `str` with `.clone()`. `dbg` prints only with `--dev`.
- Cargo needs `export PATH=/opt/homebrew/opt/rustup/bin:$PATH`.

Add what you learn here only if it would have saved you ten minutes.

## Report

End with: what works, exact test and mismatch counts, what is missing or different, contract
changes, and your last commit's SHA.
