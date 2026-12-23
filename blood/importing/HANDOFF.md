# Handoff: Blood Port — Imports End-to-End, MCP, and Shared Deduplication

Branch: `t3/blood-port-imports-end-to-end-and-mcp`
Merged `t3/set-up-blood` (including `main` at `c10cb07`, `markup`, `feeds`, `app`, and the final HTML Postlight fixes) at commit `0c46c8a`.

## Status by Part

### Part 1: Imports End-to-End (`blood/importing`, `blood/books`, `blood/compare/importing`)
- **Done:**
  - Created `blood/importing` (`package.blood`, `article.blood`, `pdf.blood`, `images.blood`, `importing_tests.blood`):
    - `importing.Article` (`books.import.ArticleParser` layer): canonical URL + full-web-address validation (`“{url}” isn’t a full web address`), `html.article` (Readability, React `$RC`/`$RR`/`$RS` streaming moves, note collection, citation/glossary/byline/site/published/excerpt metadata), HTML text escaping for `<h1>`, `books.epub.page` Markdown walking, 2-non-empty-line readable text check (`it has no text to read`), inline/lead/icon image limits and fetching, and `head_images`.
    - `importing.Pdf` (`books.import.PdfParser` layer): `pdftext.parse` sections -> `books.markdown.Doc` chapters with `display_title` headings and escaped paragraphs, `NoText` -> `Scanned`, `Unreadable` -> `BadPdf`.
    - `importing.Images` / `importing.SafeImages` (`books.import.ImageFetcher` layers): validates `sources.SharedArticle.parse` and `sources.source_address_allowed`, reuses `sources.source_network_send`'s safe redirect loop (every hop + final URL checked, no credentials, `User-Agent`, 25 MiB cap).
    - 13 unit/integration tests ported from `books/src/article.rs`, `books/src/pdf.rs`, `books/src/import.rs`, plus SSRF/redirect tests and end-to-end `prepare_article` / `prepare` / `open` tests.
  - Fixed a real Unicode word-counting bug in `blood/books/library.blood` (`count_words` used ASCII-only `std.text.split_whitespace`, causing NBSP/Unicode spaces to undercount words vs Rust).
  - Created `blood/compare/importing/` (`package.blood`, `main.blood`, `.gitignore`, `rust/Cargo.toml`, `rust/Cargo.lock`, `rust/src/main.rs`):
    - Persistent JSONL Blood worker (`compare_importing.main`) using `LocalFakeServerHttp` -> `native.URLSession` -> local loopback TCP server (never touches the external network).
    - Rust driver runs an in-process loopback fake picture server (deterministic PNG/JPEG/GIF/WebP/ICO/302-redirect/404 per URL) and compares entire saved library folders byte-for-byte (normalizing only the wall-clock `added` timestamp in `library.json` after verifying <=60s delta; all other files `books/<id>.json`, `originals/*`, `images/*`, `covers/*` compared raw byte-for-byte), plus `open()` upgrade verification after downgrading `parser` to `0`.
- **Half done / Remaining in Part 1:**
  - Carry `main` (`c10cb07`) changes from `books/src/library.rs` into `blood/books/library.blood` and `blood/books/library_tests.blood` (not started yet — diff is already in `books/src/library.rs` after merge `0c46c8a`):
    - `Library::unfinished`, `Library::share_icons`, `Library::has_icon`
    - `finish_article`, `asked_path` (`images/<id>/asked` marker), `restored`
    - `recover_article` split into `recover_text` (also tries the page as served when the kept original is only a placeholder) and `recover_notes`, plus `is_placeholder` and `has_highlights`
    - Port the two changed tests in `books/src/library.rs` (`a_resave_can_recover_a_streaming_placeholder_without_unarchiving_it` and `articles_without_an_icon_ask_each_site_once_and_change_nothing_else`) and include `finish_article` / `unfinished` / `share_icons` / `asked` paths in `blood/compare/importing`.
  - Add a pinned fetch script in `blood/compare/importing/` for the 54 public EPUBs (and Mozilla/Postlight tarballs), and run the EPUB comparison + re-run Postlight/Mozilla/PDFs after the `t3/set-up-blood` merge.

### Part 2: `blood/mcp` and `blood/compare/mcp`
- **Not started yet.**
  - Port `mcp/src/{lib.rs, store.rs, tools.rs, main.rs}` and embed `mcp/tools.json` into `blood/mcp` as an executable (`--stdio`, `--help`/`-h`, exit code 2 on bad args).
  - Port all unit tests and property tests (`mcp/src/lib.rs`, `mcp/src/tools.rs`).
  - Build `blood/compare/mcp` comparing Rust `inkling-mcp` and Blood `mcp` byte-for-byte on generated valid and malformed JSON-RPC requests against the same temporary library, verifying zero writes to the data folder.

### Part 3: One Copy of Shared Pieces
- **Done:**
  - **SHA-256:** Single pure FIPS 180-4 implementation + `host.PureHash` layer + `host.sha256_digest` / `host.sha256_hex` / `host.hex32` in `blood/host/sha256.blood` (tests in `blood/host/sha256_tests.blood`).
    - Removed duplicates: `blood/books/sha256.blood`, `blood/books/sha256_tests.blood`, `blood/sources/sha256.blood`, `blood/feeds/sha256.blood`.
    - Updated all callers in `books`, `sources`, `feeds`, `compare/books`, `compare/sources/bridge`, `compare/feeds/wasm`.
  - **HTML Entity Table:** Single WHATWG table in `blood/html/entities.blood` (only edit in `blood/html`: `fn named` -> `pub fn named`).
    - Replaced the 4,250-line duplicate table in `blood/books/entities.blood` with a call to `html.named("$name;")` (verified 0 diffs across all 2,125 entries).
    - Replaced the 4,260-line duplicate table in `blood/markup/md/entity.blood` with a call to `html.named(key)` (keeping CommonMark §2.5's rule that only names with a trailing `;` count; added `Dep { name: "html" }` to `blood/markup/package.blood`).
  - Note: verify `compare/feeds/wasm` wasm32 build and `compare/markup` if desired after this handoff.

## Comparison Coverage & Known Mismatches

Pre-merge run (before merging `t3/set-up-blood` at `0c46c8a`, total elapsed 6.7s with 4 workers):
- **Mozilla Readability (130 pages):** `129/130` exact byte-for-byte folder match (1.8s).
  - 1 mismatch: `mozilla/invalid-attributes` (`<div "="">`). `html.inner` serializes `<div "="="">`; Rust `quick-xml` aborts on the `"` attribute name and fails with `"it has no text to read"`, whereas Blood's lenient XML scanner preserves `"Lorem ipsum dolor sit amet, consectetur adipiscing elit."`.
- **Postlight Parser (170 pages):** `157/170` exact byte-for-byte folder match BEFORE merging `t3/set-up-blood` (3.0s).
  - The 13 mismatches (`genius.com`, `gothamist.com`, `sandiegouniontribune.com`, `scan.netsecurity.ne.jp`, `www.gizmodo.jp`, `www.lifehacker.jp`, `www.nytimes.com--feature`, `www.rbbtoday.com`, `www.reddit.com--external-image`, `www.reddit.com--image`, `www.rollingstone.com`, `www.slate.com`, `www.thepennyhoarder.com`) should now be fixed by the `t3/set-up-blood` HTML merge — **re-run immediately after rebuilding `compare_importing`**.
- **System PDFs (605 files from `blood/compare/pdf/system.list`, including `open()` upgrade):** `575/605` exact byte-for-byte folder match (1.9s).
  - All 30 mismatches are the exact 30 documented Quartz-vs-lopdf differences from `blood/compare/pdf/README.md` (25 indirect Info Titles resolved by Quartz, 2 Apple logo U+F8FF vs `!`, 2 Symbol alias glyphs in `bash.pdf` & `rose94.pdf`, 1 CID `/W` singleton range in `fbm_howToUse_2.pdf`).
- **Not yet run:**
  - Re-run of Mozilla 130 / Postlight 170 / System PDFs 605 after merging `t3/set-up-blood`.
  - 54 public EPUBs (`prepare` + `open` byte-for-byte folder comparison). Remember the known right difference in Rust `Doc::append_raw` (`self.rule` left set after `<hr/>`); do not copy that bug.
  - `finish_article` / `unfinished` / `share_icons` / `asked` / `recover_text` / `recover_notes` folder comparison.
  - MCP differential comparison (`blood/compare/mcp`).

## Pinned Test Corpora Addresses
- **Mozilla Readability (130 pages, `test/test-pages/*/source.html`):**
  `https://codeload.github.com/mozilla/readability/tar.gz/ab4027a8b37669745016869a37a504727992b2ba`
- **Postlight Parser (170 pages, `fixtures/*.html`):**
  `https://codeload.github.com/postlight/parser/tar.gz/e8ba7ec`
- **System PDFs (605 local files):**
  `blood/compare/pdf/system.list`
- **Public EPUBs (54 pinned):**
  - 45 EPUBs from `IDPF/epub3-samples` release `20230704`: `https://github.com/IDPF/epub3-samples/releases/download/20230704/<name>`
  - `walden.epub` and `pride-and-prejudice.epub` from `books/fetch-fixtures.sh` (Wayback Machine pinned URL for Pride and Prejudice)
  - 7 pinned Project Gutenberg EPUBs (with SHA-256 verification in the fetch script to be added in `blood/compare/importing/`).
  - Note: GitHub tarball URLs (`codeload.github.com`) were much faster and more reliable than `git fetch --depth=1` (which hit a connection reset).

## Planned Next Steps
1. Rebuild `compare_importing.main` and re-run Mozilla 130 + Postlight 170 + System PDFs 605 to confirm Postlight reaches 170/170 (or inspect any remaining diffs).
2. Port `main`'s `books/src/library.rs` additions (`Library::unfinished`, `share_icons`, `finish_article`, `images/<id>/asked`, `recover_text`, `recover_notes`, and the two changed tests) to `blood/books/library.blood` & `blood/books/library_tests.blood`, and add them to `blood/compare/importing`.
3. Write the pinned 54-EPUB fetch script in `blood/compare/importing/` and run the full 4-corpus comparison (Mozilla 130 + Postlight 170 + PDFs 605 + EPUBs 54 + finish/recover), verifying runtime stays ~1 minute.
4. Implement `blood/mcp` (`package.blood`, `lib.blood`, `store.blood`, `tools.blood`, `main.blood`, tests + property tests) and add `"mcp"` to `blood/workspace.blood`.
5. Implement `blood/compare/mcp` comparing Rust `inkling-mcp` vs Blood `mcp` byte-for-byte on generated valid and malformed JSON-RPC requests against the same temporary library, verifying zero writes.
6. Run workspace-wide `blood check`, `blood test`, `blood lint` from `blood/` and report in `PORTING.md` format.

## Things Learned (Not Written Down Elsewhere)
- **`std.text.Builder.push_byte` requires ASCII (`b < 128`)** and traps with `requires_violation` on multi-byte UTF-8 bytes. Use `s.replace(...)`, `push_scalar`, or `std.bytes.Bytes` for arbitrary UTF-8 strings.
- **`std.text.split_whitespace` is ASCII-only** (`< 0x80`). Use `std.text.is_whitespace(c)` over `s.chars()` whenever matching Rust's Unicode `str::split_whitespace()`.
- **`blood build` with multiple `entry` packages:** Because `native` declares `entry: "native.main"`, any binary depending on `native` must be built with its explicit entry function: `blood build compare_importing.main -o ...`.
- **Read-only MCP (`blood/mcp`):** `books.library.Library.open(dir)` calls `std.sys.Fs.make_dir_all(dir/books)`. To guarantee `blood/mcp` NEVER writes to the library folder, `mcp`'s `Folder` should check `is_dir(library)` and read `library.json`, `books/<id>.json`, and `highlights/<id>.json` directly without calling `Library.open`.
- **Local RFC 3339 timestamps for `blood/mcp` (`list_documents`, `list_highlights`):** Blood `std.sys.Clock.zone_offset(t)` and `std.time.at_offset(t, offset)` are built into `std` — no FFI needed to match `chrono::DateTime::<chrono::Local>::to_rfc3339_opts(SecondsFormat::Secs, false)` byte-for-byte.
- **Unicode case folding for `blood/mcp` (`search_library`):** `blood/books/search.blood` already has `fold_unicode` handling `std.text.lower_char` plus `İ` (`U+0130` -> `i\u{0307}`) and `K` (`U+212A` -> `k`) to match Rust `char::to_lowercase`.
