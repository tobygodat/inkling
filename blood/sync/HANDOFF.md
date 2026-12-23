# Handoff: `blood/sync` Port

## What is done

The entire `blood/sync` package is ported, typechecked, linted (0 errors, 0 warnings), and passing all 22 unit and property tests (`blood check sync`, `blood test sync`, `blood lint sync` all pass).

- [blood/workspace.blood](../workspace.blood): added `"sync"` to workspace members.
- [blood/sync/package.blood](package.blood): depends only on `host`.
- [blood/sync/contracts.blood](contracts.blood):
  - Security contracts matching `blood/native/security.blood` and sibling `blood/books`'s `host.Sha256`:
    - `Sha256 { fn digest(bytes: [u8]) -> [u8; 32]; }` + pure FIPS 180-4 test layer `PureSha256` (never uses `std.crypto`).
    - `Random { fn fill(mut out: [u8]) -> bool; }` + deterministic `TestRandom` and `FailingRandom` test layers (never uses `std.crypto`).
  - Core contracts matching sibling `blood/core`:
    - `SECRET_SERVER_SIGN_IN = "server-sign-in"`, `headless()`, `MemoryKeys`, `Document`, `DocumentFolder` service + `FsDocumentFolder` default layer.
  - Books contracts matching sibling `blood/books`:
    - `BookId`, `Format`, `Source`, `Chapter`, `Book`, `Position`, `Entry`, `Prepared`, `Highlight`, `Artwork`, `ImageFetcher`, `BookParser`, `Library`, `book_id`, `image_dir`, `book_path`, `write_atomic`, `store_artwork`, `stored_image`, `load_book`, `store_book`, `highlights_load`, `highlights_save`, exact serde-compatible JSON codecs.
- [blood/sync/transport.blood](transport.blood): `Method`, `Response`, `Transport` service, `MAX_FILE_BYTES = 25 * 1024 * 1024`, `CONNECT_TIMEOUT_MS = 10_000`, `TOTAL_TIMEOUT_MS = 120_000`, `Net` layer over `host.Http` with `redirects: false`, `timeout_ms: 10_000`, `total_ms: 120_000`, `max_bytes: MAX_FILE_BYTES`, and belt-and-suspenders body-size check; maps all `host.HttpError` to `Error.Offline`.
- [blood/sync/api.blood](api.blood): `Body`, `Api` (no `Show`, private `token`), `answer` (401 -> `Error.SignedOut`), `send`, `bad_answer`, `refused`.
- [blood/sync/account.blood](account.blood): `SignIn` (no `Show`), `Begun` (no `Show`), `begin_sign_in`, `Begun.finish`, `SignIn.token` (refresh rotation + `invalid_grant` -> `Error.SignedOut`), `SignIn.load`/`save`/`agents_address`, `Loopback` (127.0.0.1:0 via `std.sys.Net`, non-blocking accept, 100 ms sleep, 10 s per-connection read timeout, 8192-byte request line cap, 404 on non-`/callback`, 200 HTML on `/callback`, cancellation via `std.sync.Atomic<bool>`, deadline timeout -> `Error.Unfinished`), RFC 7636 S256 PKCE, `parse_params`, `decode_query_component`, `encode_query`, `utf8_lossy`, RFC 4648 `base64url_encode`, `base64_encode`, `base64_decode`.
- [blood/sync/documents.blood](documents.blood): `DocState`, `Base`, `LocalDoc`, `DocChange`, `DocOutcome`, `Disk`, `DiskError`, `doc_hash`, `documents_sync` (lexicographical ID iteration matching `BTreeSet`, alphabetical JSON request keys matching `serde_json::json!`, 3-try `keep_copy`, 409 handling), `documents_apply`, `DocState.to_pretty_json` (sorted keys, 2-space pretty JSON matching `sync.json`) and `from_json_bytes`.
- [blood/sync/artwork.blood](artwork.blood): `0.lead`/`0.icon` upload, download, `artwork-sync.json` receipt, `artwork_repair` with 4-item budget and 86,400 s check window.
- [blood/sync/library.blood](library.blood): `MAX_HIGHLIGHTS_PER_POST = 500`, `LibraryOutcome`, `library_sync` (reverse-order upload, cover backfill, position sync, download with `book.id` verification, 404-tolerant highlights sync in 500-item batches, inbox & incoming settlement preserving `out.imported` on post-settlement network failures), `TransportImageFetcher`, `book_images`.
- [blood/sync/fake.blood](fake.blood): `FAKE_SERVER`, `FAKE_CODE`, `fake_way_back`, `Fake` (in-memory and JSON-file-backed via `Fake.at`, using a 1-slot `Channel<FakeState>` as a lock so `Fake.with` holds mutual exclusion across caller closures), `FakeTransport`, full OAuth + `/v1/*` route emulation matching `sync/src/fake.rs`.
- [blood/sync/sync.blood](sync.blood): `SERVER`, `NEWSLETTER_ADDRESS`, `Error`, `now_millis`, `Synced`, `run` (checks `/v1/readwise` before `library_sync`), `readwise`, `Feed`, `SavedUrl`, `save_url`, `feeds`, `follow_feed`, `unfollow_feed`, `new_device`, `load_state`, `save_state`.
- [blood/sync/client.blood](client.blood): logic ported from `ffi/src/sync.rs` (`SyncClient`, `SignInSession`, `PendingSync`, `SyncReport`, `StagedIncoming`, `stage_fake_incoming`, `PageDisk` protecting `open_doc` and `held_docs`, `save_rotated`, `with_sign_in`, highlight re-merge under live lock).
- [blood/sync/tests.blood](tests.blood): 22 passing tests covering every test from `sync/src/{account,documents,library,lib}.rs` and `ffi/src/sync.rs`, the proptest regression from `sync/proptest-regressions/documents.txt`, a 200-sequence randomized document property test, loopback 404/200/timeout/cancel, `Net` redirects/timeouts/25 MiB cap/token hiding, signed-out isolation, full disk, crash recovery, step-by-step interruptions, duplicate 409, Readwise inbox, cover backfill, legacy 404 highlights, bad book id, `save_url`, and `save_rotated` guards.

## What is half done

- [blood/compare/sync/](../compare/sync/):
  - Written (not yet built or run):
    - `blood/compare/sync/.gitignore`
    - `blood/compare/sync/Cargo.toml`
    - `blood/compare/sync/build.sh`
    - `blood/compare/sync/driver.blood` (implements `doc_seq`, `disk_seq`, `cross_read`, and `worker_bridge` modes — not yet compiled with `blood build`, so expect minor Blood compiler/ownership fixups on first build)
  - Not yet written:
    - `blood/compare/sync/src/main.rs` (Rust side of the 10,000+ sequence differential harness)
    - Local Cloudflare Worker test harness (e.g., `blood/compare/sync/worker.test.js` or script running `driver.blood`'s `worker_bridge` mode against the real local Worker in `server/` or `blood/server/` via Miniflare/Vitest).

## Comparison with Rust status

- **Covered so far**: All Rust unit/integration/property tests from `sync/` and `ffi/src/sync.rs` have been ported and pass in `blood/sync/tests.blood` (22/22).
- **Not yet covered**:
  - Differential comparison (`blood/compare/sync`) has NOT yet been built or executed against Rust `inkling-sync` (0 of 10,000+ sequences run so far).
  - Live protocol test against the real local Cloudflare Worker (`server/` or `blood/server/` workerd/Vitest) has NOT yet been run.

## Known differences / contract changes to report

1. **`blood/host/host.blood` and `blood/native/security.blood`**:
   - Need `host.Sha256 { fn digest(bytes: [u8]) -> [u8; 32]; }` (matching sibling `blood/books`) and `host.Random { fn fill(mut out: [u8]) -> bool; }` (or a combined `host.Crypto`), with `blood/native` providing layers over `native.sha256` (`CC_SHA256`) and `native.random_bytes` (`SecRandomCopyBytes`). Currently declared locally in `blood/sync/contracts.blood`.
   - `host.Request` has `timeout_ms` (mapped to `NSMutableURLRequest.timeoutInterval`, i.e., per-silence timeout) and `total_ms` (mapped to `timeoutIntervalForResource`), with no separate connect-only timeout field because `NSURLSession` does not expose a connect-only timeout. `Net` sets `timeout_ms: 10_000`, `total_ms: 120_000`, `redirects: false`, `max_bytes: 25 * 1024 * 1024`.
   - Minor note: Rust `sync/src/transport.rs` passed `MAX_FILE_BYTES as u64 + 1024` to `ureq::limit`, while `blood/sync/transport.blood` sets `req.max_bytes = MAX_FILE_BYTES` (exact 25 MiB cap; `native/http.blood` fails strictly when `> req.max_bytes`).
2. **Known mismatches**: None discovered yet (differential run not yet executed). Watch out when running `compare/sync` for:
   - `std.json.format_pretty` vs `serde_json::to_vec_pretty` whitespace on empty objects `{}` / empty arrays `[]` and float formatting (`f32`/`f64`, e.g. `0.0` vs `0`, `0.25`, `0.6f32`).
   - `saved_at` on `deleted: true` document PUTs uses wall-clock `now_millis()` in both Rust and Blood (must be normalized or range-checked when comparing raw request bytes).
   - `artwork-sync.json`'s `checked` field uses wall-clock seconds.

## What was planned next

1. Write `blood/compare/sync/src/main.rs` to drive `target/sync-driver` across:
   - 10,000+ seeded 2- and 3-device `doc_seq` runs (edits, conflicts, deletes, typing during sync, held/open docs, full disk, step-by-step offline interruptions, duplicate 409, crash losing `sync.json`), comparing every HTTP request, `sync.json`, `documents/*.md`, and final server state byte-for-byte.
   - ~200 seeded real-filesystem `disk_seq` runs (documents + library: books, chapters, inline images, covers, positions, 505-highlight batching, article artwork + `artwork-sync.json`, feeds, Readwise, `save_url`) comparing all requests and every file on disk byte-for-byte, plus cross-opening Rust's folder in Blood (`cross_read`) and Blood's folder in Rust.
2. Run `blood/compare/sync/build.sh` and fix any compilation issues in `driver.blood` / `main.rs`, then execute the full differential run (~1 minute target) and eliminate every mismatch found.
3. Add a local Worker test script in `blood/compare/sync/` that runs `driver.blood`'s `worker_bridge` mode against the real local Cloudflare Worker (`server/` or `blood/server/` under workerd/Vitest — never the deployed Worker), exercising real OAuth + PKCE S256 + refresh + D1 documents + KV/D1 books/highlights/save/readwise/feeds. Also test `Net` over `host.Http` against a real localhost HTTP server.
4. Run final `blood check`, `blood test`, and `blood lint` from `blood/` and prepare the `PORTING.md` report.

## Blood 0.0.19 learnings not in `PORTING.md`

- `match try expr { ... }` is a syntax error because `try` parses `{ ... }` as a `try` block; always bind `let r = try expr` first, then `match r { ... }`.
- `layer` declarations must be top-level (cannot be nested inside `test` or `fn` bodies).
- Passing a `linear` handle (like `Shared<Mutex<T>>`) to a parameterized `layer L(x: Shared<...>)` borrows `x`; do NOT pass `x.share()` inline in `provide { L(x.share()) }` or the temporary `Shared` will trigger `linear_not_consumed`. Pass `L(x)` directly.
- Blood closures are second-class and cannot be forwarded into `Shared.with_mutex`. For `Fake.with<R>(f, body)` to hold mutual exclusion across an arbitrary caller closure, `Fake` uses a capacity-1 `std.sync.Channel<FakeState>` (`recv` to lock/take, `try_send` to unlock/return).
- `std.r#test.TempDir.path()` is a method (`tmp.path()`), and `tmp.close()` fails `std.sys.IoError`, so cleanup in tests is `defer { let _ = try tmp.close() }`.
- Inside `fn Foo.bar(self, ...)`, an unqualified call to `bar(...)` resolves to the method `Foo.bar` instead of a free function `sync.bar`; qualify as `sync.bar(...)`.
- Service methods cannot carry a `needs { ... }` clause on the `service` declaration itself (put `needs` on the implementing `layer`).
- `blood lint` flags `try { ... } catch { _ => {} }` as warning `empty_catch_swallow`, whereas `let _ = try expr` is only an `advice` (`silent_try_discard`, exit code 0).
- `std.sys.Clock.now()` is monotonic nanoseconds (`u64`); `std.sys.Clock.wall()` is wall-clock `Timestamp { ns: i64 }`.
