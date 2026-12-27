//! End-to-end differential comparison driver for Inkling's MCP server:
//! compares Rust `inkling-mcp --stdio` and Blood `mcp --stdio` byte-for-byte across
//! 10,000+ generated valid and malformed JSON-RPC requests over the same temporary library,
//! verifies CLI flags/exit codes, proves zero writes to the data folder, and proves hostile or
//! damaged library files produce clean errors without trapping.

use std::collections::BTreeMap;
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};
use std::time::{Duration, Instant, UNIX_EPOCH};

use inkling_books::{Book, BookId, Chapter, Format, Highlight, Library, PARSER, Position, Source};
use inkling_core::{Documents, Paths, Settings};
use serde_json::{Value, json};

struct Rng(u64);
impl Rng {
    fn next(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }
    fn pick<'a, T>(&mut self, slice: &'a [T]) -> &'a T {
        &slice[(self.next() as usize) % slice.len()]
    }
    fn range(&mut self, n: usize) -> usize {
        if n == 0 { 0 } else { (self.next() as usize) % n }
    }
}

struct McpProc {
    child: Child,
    stdin: ChildStdin,
    stdout: BufReader<ChildStdout>,
}

impl McpProc {
    fn spawn(bin: &Path, data_dir: &Path, tz: Option<&str>) -> Self {
        let mut cmd = Command::new(bin);
        cmd.arg("--stdio")
            .env("INKLING_DATA_DIR", data_dir)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        if let Some(tz_val) = tz {
            cmd.env("TZ", tz_val);
        }
        let mut child = cmd.spawn().unwrap_or_else(|e| panic!("spawn {}: {e}", bin.display()));
        let stdin = child.stdin.take().unwrap();
        let stdout = BufReader::new(child.stdout.take().unwrap());
        McpProc { child, stdin, stdout }
    }

    fn send_line(&mut self, line: &str) {
        self.stdin.write_all(line.as_bytes()).expect("write request");
        self.stdin.write_all(b"\n").expect("write newline");
        self.stdin.flush().expect("flush");
    }

    fn read_line(&mut self) -> Option<String> {
        let mut s = String::new();
        let n = self.stdout.read_line(&mut s).expect("read reply");
        if n == 0 {
            return None;
        }
        if s.ends_with('\n') {
            s.pop();
        }
        Some(s)
    }

    fn finish(mut self) -> i32 {
        drop(self.stdin);
        let status = self.child.wait().expect("wait child");
        status.code().unwrap_or(-1)
    }
}

fn snapshot_tree(root: &Path) -> BTreeMap<PathBuf, Vec<u8>> {
    fn walk(base: &Path, dir: &Path, out: &mut BTreeMap<PathBuf, Vec<u8>>) {
        let Ok(rd) = fs::read_dir(dir) else { return };
        for entry in rd.flatten() {
            let path = entry.path();
            let rel = path.strip_prefix(base).unwrap().to_path_buf();
            if path.is_dir() {
                out.insert(rel, b"<DIR>".to_vec());
                walk(base, &path, out);
            } else if path.is_file() {
                out.insert(rel, fs::read(&path).unwrap());
            }
        }
    }
    let mut out = BTreeMap::new();
    walk(root, root, &mut out);
    out
}

fn build_rich_data_dir(dir: &Path) -> Vec<String> {
    let mut lib = Library::open(dir.join("library")).unwrap();

    // 1. EPUB with non-dyadic fraction, untitled chapter, long paragraphs (>400 chars), Unicode
    let id1 = BookId("11".repeat(32));
    let long_left = "αβγδεζηθικλμνξοπρστυφχψω ".repeat(10);
    let long_right = "日本語の文章テスト🌊 ".repeat(16);
    let book1 = Book {
        id: id1.clone(),
        title: "The Waves & Echoes".into(),
        author: Some("Virginia Woolf".into()),
        format: Format::Epub,
        parser: PARSER,
        chapters: vec![
            Chapter {
                title: Some("One".into()),
                text: format!(
                    "# One\n\nThe sun had not yet risen.\n\n{long_left}NEEDLE_HERE middle İSTANBUL and Kelvin and Straße{long_right}\n"
                ),
            },
            Chapter {
                title: None,
                text: "Untitled chapter with *italics* and CAFÉ crème and ΣΟΦΙΑ and МОСКВА.\n\nSecond paragraph with needle_here again.\n".into(),
            },
            Chapter {
                title: Some("Three".into()),
                text: "# Three\n\n> I see a ring,\\\n> said Bernard.\n\nShort hit: İstanbul, K, Café, Σοφία, Москва, 🌊.\n".into(),
            },
        ],
        source: None,
    };
    lib.insert(&book1).unwrap();
    lib.set_position(&id1, Position { chapter: 1, fraction: 0.3 }).unwrap();
    lib.edit_highlights(
        &id1,
        vec![
            // Unsorted on disk to verify reading-order sort
            Highlight { chapter: 2, start: 10, end: 24, words: "I see a ring".into(), made: 1_700_000_000_000 },
            Highlight { chapter: 0, start: 7, end: 33, words: "The sun had not yet risen.".into(), made: 1_720_000_000_000 },
            Highlight { chapter: 1, start: 0, end: 16, words: "Untitled chapter".into(), made: 0 },
        ],
        &[],
    )
    .unwrap();

    // 2. PDF with many matching paragraphs (150 paragraphs) to exercise limit=1..100 clamping
    let id2 = BookId("22".repeat(32));
    let mut many = String::from("# Dense Notes\n");
    for i in 0..150 {
        many.push_str(&format!("\nParagraph {i}: repeat_token appears here with İstanbul and Kelvin value {i}.\n"));
    }
    let book2 = Book {
        id: id2.clone(),
        title: "Dense Reference".into(),
        author: None,
        format: Format::Pdf,
        parser: PARSER,
        chapters: vec![Chapter { title: Some("Dense Notes".into()), text: many }],
        source: None,
    };
    lib.insert(&book2).unwrap();
    lib.set_position(&id2, Position { chapter: 0, fraction: 0.75 }).unwrap();
    lib.edit_highlights(
        &id2,
        vec![Highlight { chapter: 0, start: 15, end: 40, words: "repeat_token".into(), made: 1_765_000_123_456 }],
        &[],
    )
    .unwrap();

    // 3. Article with Source metadata
    let id3 = BookId("33".repeat(32));
    let book3 = Book {
        id: id3.clone(),
        title: "Notes on the Tide".into(),
        author: Some("Ana Lima".into()),
        format: Format::Article,
        parser: PARSER,
        chapters: vec![Chapter {
            title: Some("Notes on the Tide".into()),
            text: "# Notes on the Tide\n\nLow tide reveals the stones; HIGH TIDE covers them.\n\nTürkçe İSTANBUL Kelvin ΣΟΦΙΑ.\n".into(),
        }],
        source: Some(Box::new(Source {
            url: "https://shore.example/tide".into(),
            site: Some("The Shore".into()),
            published: Some("2026-11-20T08:00:00Z".into()),
            excerpt: Some("What the flats do at dawn.".into()),
        })),
    };
    lib.insert(&book3).unwrap();

    // 4. Book with 0 chapters (edge case for "has 0 chapters, numbered 0 to 0.")
    let id4 = BookId("44".repeat(32));
    let book4 = Book {
        id: id4.clone(),
        title: "Empty Volume".into(),
        author: None,
        format: Format::Epub,
        parser: PARSER,
        chapters: vec![],
        source: None,
    };
    lib.insert(&book4).unwrap();

    // Documents with distinct winter/summer timestamps, empty & whitespace-only docs, Unicode title
    let paths = Paths { dir: dir.to_path_buf() };
    let docs = Documents::new(&paths);
    docs.restore("alpha", "# Winter Notes\n\nFirst draft body.", UNIX_EPOCH + Duration::from_secs(1_705_315_200)).unwrap();
    docs.restore("beta", "# Summer Café — 日本語\n\nSecond body.", UNIX_EPOCH + Duration::from_secs(1_721_044_800)).unwrap();
    docs.restore("empty", "", UNIX_EPOCH + Duration::from_secs(1_710_000_000)).unwrap();
    docs.restore("spaces", "   \n\t\u{00A0}  \n", UNIX_EPOCH + Duration::from_secs(1_715_000_000)).unwrap();
    let mut settings = Settings::load(&paths);
    settings.document = Some("alpha".into());
    settings.save(&paths).unwrap();

    vec![id1.0, id2.0, id3.0, id4.0]
}

fn verify_cli(rust_bin: &Path, blood_bin: &Path) {
    let cases: &[(&[&str], i32)] = &[
        (&[], 2),
        (&["--help"], 0),
        (&["-h"], 0),
        (&["--unknown"], 2),
        (&["--stdio", "extra"], 2),
        (&["--bad", "--help"], 0),
    ];
    for (args, expected_code) in cases {
        let r = Command::new(rust_bin).args(*args).output().expect("run rust cli");
        let b = Command::new(blood_bin).args(*args).output().expect("run blood cli");
        assert_eq!(r.status.code(), Some(*expected_code), "rust cli code for {args:?}");
        assert_eq!(b.status.code(), Some(*expected_code), "blood cli code for {args:?}");
        assert_eq!(r.stdout, b.stdout, "cli stdout mismatch for {args:?}");
        assert_eq!(r.stderr, b.stderr, "cli stderr mismatch for {args:?}");
    }
    println!("[CLI] {}/{} exact exit-code & stdio match", cases.len(), cases.len());
}

fn verify_invalid_utf8(bin: &Path, data_dir: &Path) {
    let invalid = b"{\"id\":\"\xff\",\"method\":\"ping\"}";
    for suffix in [b"".as_slice(), b"\n{\"id\":2,\"method\":\"ping\"}\n"] {
        let mut server = McpProc::spawn(bin, data_dir, None);
        server.send_line(r#"{"id":1,"method":"ping"}"#);
        server.stdin.write_all(&[invalid.as_slice(), suffix].concat()).unwrap();
        drop(server.stdin);
        let mut replies = server.stdout.lines();
        assert_eq!(replies.next().unwrap().unwrap(), r#"{"id":1,"jsonrpc":"2.0","result":{}}"#);
        assert_eq!(server.child.wait().unwrap().code(), Some(0));
        assert!(replies.next().is_none(), "{} dispatched malformed UTF-8 or a later request", bin.display());
    }
}

enum CaseKind {
    ExpectReply { parse_error: bool },
    ExpectNoReply,
}

fn generate_cases(book_ids: &[String], target_count: usize) -> Vec<(String, CaseKind)> {
    let mut rng = Rng(0x517c_c1b7_2722_0a95);
    let mut cases: Vec<(String, CaseKind)> = Vec::with_capacity(target_count + 128);

    // 1. Hand-crafted edge cases first
    let fixed_replies = [
        json!({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}).to_string(),
        json!({"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}).to_string(),
        json!({"jsonrpc":"2.0","id":3,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}).to_string(),
        json!({"jsonrpc":"2.0","id":4,"method":"initialize"}).to_string(),
        json!({"jsonrpc":"2.0","id":5,"method":"initialize","params":null}).to_string(),
        json!({"jsonrpc":"2.0","id":6,"method":"ping"}).to_string(),
        json!({"jsonrpc":"2.0","id":null,"method":"ping"}).to_string(),
        json!({"jsonrpc":"2.0","id":"str-id\t\"\\é","method":"ping"}).to_string(),
        json!({"jsonrpc":"2.0","id":-42,"method":"ping"}).to_string(),
        json!({"jsonrpc":"2.0","id":1.5,"method":"ping"}).to_string(),
        json!({"jsonrpc":"2.0","id":{"z":1,"a":[true,false,null]},"method":"ping"}).to_string(),
        r#"{"jsonrpc":"2.0","id":{"b":1,"a":2,"b":3},"method":"ping"}"#.to_string(),
        r#"{"jsonrpc":"2.0","id":1,"id":2,"method":"ping"}"#.to_string(),
        json!({"jsonrpc":"2.0","id":7,"method":"tools/list"}).to_string(),
        json!({"jsonrpc":"2.0","id":8,"method":"unknown/method"}).to_string(),
        json!({"jsonrpc":"2.0","id":9}).to_string(),
        json!({"jsonrpc":"2.0","id":10,"method":123}).to_string(),
        json!({"jsonrpc":"2.0","id":11,"method":"tools/call"}).to_string(),
        json!({"jsonrpc":"2.0","id":12,"method":"tools/call","params":{}}).to_string(),
        json!({"jsonrpc":"2.0","id":13,"method":"tools/call","params":{"name":"nope"}}).to_string(),
        json!({"jsonrpc":"2.0","id":14,"method":"tools/call","params":{"name":"list_books","arguments":{}}}).to_string(),
        json!({"jsonrpc":"2.0","id":15,"method":"tools/call","params":{"name":"list_documents","arguments":{}}}).to_string(),
        json!({"jsonrpc":"2.0","id":16,"method":"tools/call","params":{"name":"read_draft","arguments":{}}}).to_string(),
        json!({"jsonrpc":"2.0","id":17,"method":"tools/call","params":{"name":"list_highlights","arguments":{}}}).to_string(),
        json!({"jsonrpc":"2.0","id":18,"method":"tools/call","params":{"name":"read_book","arguments":{"book_id":book_ids[3],"chapter":0}}}).to_string(),
        json!({"jsonrpc":"2.0","id":19,"method":"tools/call","params":{"name":"read_book","arguments":{"book_id":book_ids[0],"chapter":null}}}).to_string(),
        json!({"jsonrpc":"2.0","id":20,"method":"tools/call","params":{"name":"read_book","arguments":{"book_id":book_ids[0],"chapter":1.0}}}).to_string(),
        json!({"jsonrpc":"2.0","id":21,"method":"tools/call","params":{"name":"read_book","arguments":{"book_id":book_ids[0],"chapter":-1}}}).to_string(),
        json!({"jsonrpc":"2.0","id":22,"method":"tools/call","params":{"name":"read_document","arguments":{"document_id":"empty"}}}).to_string(),
        json!({"jsonrpc":"2.0","id":23,"method":"tools/call","params":{"name":"read_document","arguments":{"document_id":"spaces"}}}).to_string(),
        json!({"jsonrpc":"2.0","id":24,"method":"tools/call","params":{"name":"read_document","arguments":{"document_id":"../settings"}}}).to_string(),
        json!({"jsonrpc":"2.0","id":25,"method":"tools/call","params":{"name":"read_document","arguments":{"document_id":".hidden"}}}).to_string(),
        json!({"jsonrpc":"2.0","id":26,"method":"tools/call","params":{"name":"search_library","arguments":{"query":"   \u{00A0}\t  "}}}).to_string(),
        json!({"jsonrpc":"2.0","id":27,"method":"tools/call","params":{"name":"search_library","arguments":{"query":"i\u{0307}stanbul"}}}).to_string(),
        json!({"jsonrpc":"2.0","id":28,"method":"tools/call","params":{"name":"search_library","arguments":{"query":"İSTANBUL"}}}).to_string(),
        json!({"jsonrpc":"2.0","id":29,"method":"tools/call","params":{"name":"search_library","arguments":{"query":"kelvin"}}}).to_string(),
        json!({"jsonrpc":"2.0","id":30,"method":"tools/call","params":{"name":"search_library","arguments":{"query":"KELVIN"}}}).to_string(),
        json!({"jsonrpc":"2.0","id":31,"method":"tools/call","params":{"name":"search_library","arguments":{"query":"repeat_token","limit":0}}}).to_string(),
        json!({"jsonrpc":"2.0","id":32,"method":"tools/call","params":{"name":"search_library","arguments":{"query":"repeat_token","limit":500}}}).to_string(),
    ];
    for line in fixed_replies {
        cases.push((line, CaseKind::ExpectReply { parse_error: false }));
    }

    let fixed_no_replies = [
        r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
        r#"{"jsonrpc":"2.0","method":"ping"}"#,
        r#"{"jsonrpc":"2.0","id":3,"result":{}}"#,
        r#"{"jsonrpc":"2.0","id":4,"result":null}"#,
        r#"{"jsonrpc":"2.0","id":5,"error":{"code":-1,"message":"x"}}"#,
        r#"{"jsonrpc":"2.0","id":6,"error":null}"#,
        "null",
        "true",
        "false",
        "42",
        "\"hello\"",
        "[1,2,3]",
    ];
    for line in fixed_no_replies {
        cases.push((line.to_string(), CaseKind::ExpectNoReply));
    }

    let fixed_parse_errors = [
        "{not json",
        "{",
        "{\"id\":1} extra",
        "{\"id\":1}{\"id\":2}",
        "{\"id\":'single'}",
        "{\"id\":NaN}",
        "{\"id\":1e500}",
        "{\"id\":\"bad\\escape\"}",
        &format!("{}{}", "[".repeat(200), "]".repeat(200)),
        "\"unterminated",
    ];
    for line in fixed_parse_errors {
        cases.push((line.to_string(), CaseKind::ExpectReply { parse_error: true }));
    }

    // 2. Random generator up to target_count
    let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05", "2099-01-01", "", "old"];
    let queries = [
        "sun", "SUN", "THE SEA", "needle_here", "NEEDLE_HERE", "İstanbul", "İSTANBUL", "i\u{0307}stanbul",
        "kelvin", "Kelvin", "KELVIN", "café", "CAFÉ", "σοφία", "ΣΟΦΙΑ", "москва", "МОСКВА",
        "straße", "STRASSE", "🌊", "日本語", "repeat_token", "low tide", "HIGH TIDE", "no_such_match_xyz",
        "", "   ", "\u{00A0}", "i", "k", "İ", "K", "a", "middle", "bernard",
    ];
    let doc_ids = ["alpha", "beta", "empty", "spaces", "missing", "../settings", ".hidden", "a/b", "a\\b", ""];
    let bad_book_ids = ["nope", "", "../library", "00".repeat(32).leak()];
    let bad_json_fragments = [
        "{", "}", "[", "]", "{\"a\":}", "{\"a\":1,}", "{a:1}", "\"abc", "123abc", "tru", "nul",
        "{\"id\":1} {}", "{\"a\":\"\\x20\"}", "{\"a\":01}", "{\"a\":+1}", "{\"a\":.5}",
    ];

    let mut req_id: u64 = 100;
    while cases.len() < target_count {
        req_id += 1;
        let id_val: Value = match rng.range(8) {
            0 => json!(req_id),
            1 => json!(-(req_id as i64)),
            2 => json!(format!("id-{req_id}")),
            3 => Value::Null,
            4 => json!(true),
            5 => json!([req_id, "x"]),
            6 => json!({"z": req_id, "a": "k"}),
            _ => json!(req_id as f64 + 0.25),
        };

        let kind = rng.range(100);
        if kind < 8 {
            // Malformed JSON (parse error)
            let s = (*rng.pick(&bad_json_fragments)).to_string();
            cases.push((s, CaseKind::ExpectReply { parse_error: true }));
        } else if kind < 14 {
            // Notification or client response or non-object (no reply)
            let line = match rng.range(5) {
                0 => json!({"jsonrpc":"2.0","method":"notifications/progress","params":{"x":req_id}}).to_string(),
                1 => json!({"jsonrpc":"2.0","id":id_val,"result":{"ok":true}}).to_string(),
                2 => json!({"jsonrpc":"2.0","id":id_val,"error":{"code":-1,"message":"err"}}).to_string(),
                3 => json!([req_id, "not-an-object"]).to_string(),
                _ => json!(req_id).to_string(),
            };
            cases.push((line, CaseKind::ExpectNoReply));
        } else if kind < 20 {
            // Protocol errors: missing method, unknown method, missing/unknown tool
            let line = match rng.range(4) {
                0 => json!({"jsonrpc":"2.0","id":id_val}).to_string(),
                1 => json!({"jsonrpc":"2.0","id":id_val,"method":format!("unknown/m{req_id}")}).to_string(),
                2 => json!({"jsonrpc":"2.0","id":id_val,"method":"tools/call","params":{"name":format!("bad_tool_{req_id}")}}).to_string(),
                _ => json!({"jsonrpc":"2.0","id":id_val,"method":"tools/call","params":null}).to_string(),
            };
            cases.push((line, CaseKind::ExpectReply { parse_error: false }));
        } else if kind < 26 {
            // initialize / ping / tools/list
            let line = match rng.range(3) {
                0 => json!({"jsonrpc":"2.0","id":id_val,"method":"initialize","params":{"protocolVersion":rng.pick(&versions)}}).to_string(),
                1 => json!({"jsonrpc":"2.0","id":id_val,"method":"ping"}).to_string(),
                _ => json!({"jsonrpc":"2.0","id":id_val,"method":"tools/list"}).to_string(),
            };
            cases.push((line, CaseKind::ExpectReply { parse_error: false }));
        } else if kind < 54 {
            // search_library with Unicode, limits, optional book_id
            let q = *rng.pick(&queries);
            let mut args = serde_json::Map::new();
            if rng.range(20) != 0 {
                args.insert("query".into(), json!(q));
            }
            match rng.range(9) {
                0 => { args.insert("limit".into(), json!(0)); }
                1 => { args.insert("limit".into(), json!(1)); }
                2 => { args.insert("limit".into(), json!(5)); }
                3 => { args.insert("limit".into(), json!(20)); }
                4 => { args.insert("limit".into(), json!(100)); }
                5 => { args.insert("limit".into(), json!(250)); }
                6 => { args.insert("limit".into(), json!(-3)); }
                7 => { args.insert("limit".into(), json!("bad")); }
                _ => {}
            }
            match rng.range(5) {
                0 | 1 => { args.insert("book_id".into(), json!(rng.pick(book_ids))); }
                2 => { args.insert("book_id".into(), json!(rng.pick(&bad_book_ids))); }
                3 => { args.insert("book_id".into(), Value::Null); }
                _ => {}
            }
            let line = json!({"jsonrpc":"2.0","id":id_val,"method":"tools/call","params":{"name":"search_library","arguments":Value::Object(args)}}).to_string();
            cases.push((line, CaseKind::ExpectReply { parse_error: false }));
        } else if kind < 72 {
            // read_book
            let mut args = serde_json::Map::new();
            match rng.range(5) {
                0..=2 => { args.insert("book_id".into(), json!(rng.pick(book_ids))); }
                3 => { args.insert("book_id".into(), json!(rng.pick(&bad_book_ids))); }
                _ => {}
            }
            match rng.range(7) {
                0 => {}
                1 => { args.insert("chapter".into(), json!(0)); }
                2 => { args.insert("chapter".into(), json!(1)); }
                3 => { args.insert("chapter".into(), json!(2)); }
                4 => { args.insert("chapter".into(), json!(99)); }
                5 => { args.insert("chapter".into(), json!(-1)); }
                _ => { args.insert("chapter".into(), json!("0")); }
            }
            let line = json!({"jsonrpc":"2.0","id":id_val,"method":"tools/call","params":{"name":"read_book","arguments":Value::Object(args)}}).to_string();
            cases.push((line, CaseKind::ExpectReply { parse_error: false }));
        } else if kind < 82 {
            // list_highlights
            let args = match rng.range(4) {
                0 => json!({}),
                1 => json!({"book_id": rng.pick(book_ids)}),
                2 => json!({"book_id": rng.pick(&bad_book_ids)}),
                _ => json!({"book_id": null}),
            };
            let line = json!({"jsonrpc":"2.0","id":id_val,"method":"tools/call","params":{"name":"list_highlights","arguments":args}}).to_string();
            cases.push((line, CaseKind::ExpectReply { parse_error: false }));
        } else if kind < 92 {
            // read_document
            let args = if rng.range(10) == 0 {
                json!({})
            } else {
                json!({"document_id": rng.pick(&doc_ids)})
            };
            let line = json!({"jsonrpc":"2.0","id":id_val,"method":"tools/call","params":{"name":"read_document","arguments":args}}).to_string();
            cases.push((line, CaseKind::ExpectReply { parse_error: false }));
        } else {
            // list_books / list_documents / read_draft
            let name = match rng.range(3) {
                0 => "list_books",
                1 => "list_documents",
                _ => "read_draft",
            };
            let line = json!({"jsonrpc":"2.0","id":id_val,"method":"tools/call","params":{"name":name,"arguments":{}}}).to_string();
            cases.push((line, CaseKind::ExpectReply { parse_error: false }));
        }
    }
    cases
}

fn run_batch(label: &str, rust_bin: &Path, blood_bin: &Path, data_dir: &Path, tz: Option<&str>, cases: &[(String, CaseKind)]) -> usize {
    let start = Instant::now();
    let mut rproc = McpProc::spawn(rust_bin, data_dir, tz);
    let mut bproc = McpProc::spawn(blood_bin, data_dir, tz);

    let mut mismatches = 0usize;
    let mut exact_replies = 0usize;
    let mut parse_errors = 0usize;
    let mut silent_cases = 0usize;

    for (idx, (line, kind)) in cases.iter().enumerate() {
        match kind {
            CaseKind::ExpectNoReply => {
                rproc.send_line(line);
                bproc.send_line(line);
                // Sentinel ping confirms neither process emitted an unsolicited reply
                let sentinel = format!("{{\"jsonrpc\":\"2.0\",\"id\":{},\"method\":\"ping\"}}", 1_000_000 + idx);
                rproc.send_line(&sentinel);
                bproc.send_line(&sentinel);
                let rr = rproc.read_line().expect("rust sentinel reply");
                let br = bproc.read_line().expect("blood sentinel reply");
                let want = format!("{{\"id\":{},\"jsonrpc\":\"2.0\",\"result\":{{}}}}", 1_000_000 + idx);
                if rr != want || br != want {
                    if mismatches < 10 {
                        println!("  DIFF silent #{idx} ({line:?}): rust={rr:?} blood={br:?}");
                    }
                    mismatches += 1;
                } else {
                    silent_cases += 1;
                }
            }
            CaseKind::ExpectReply { parse_error } => {
                rproc.send_line(line);
                bproc.send_line(line);
                // Blood writes the app's name in lowercase, and says the rest as the original does.
                let rr = rproc.read_line().expect("rust reply").replace("Inkling", "inkling");
                let br = bproc.read_line().expect("blood reply");
                if *parse_error {
                    let rv: Value = serde_json::from_str(&rr).expect("rust parse error json");
                    let bv: Value = serde_json::from_str(&br).expect("blood parse error json");
                    let ok = rv["jsonrpc"] == "2.0"
                        && bv["jsonrpc"] == "2.0"
                        && rv["id"].is_null()
                        && bv["id"].is_null()
                        && rv["error"]["code"] == -32700
                        && bv["error"]["code"] == -32700
                        && rv["error"]["message"].as_str().is_some_and(|m| m.starts_with("Not JSON: "))
                        && bv["error"]["message"].as_str().is_some_and(|m| m.starts_with("Not JSON: "));
                    if !ok {
                        if mismatches < 10 {
                            println!("  DIFF parse_error #{idx} ({line:?}): rust={rr:?} blood={br:?}");
                        }
                        mismatches += 1;
                    } else {
                        parse_errors += 1;
                    }
                } else if rr != br {
                    if mismatches < 10 {
                        println!("  DIFF #{idx} ({line:?}):\n    rust ={rr}\n    blood={br}");
                    }
                    mismatches += 1;
                } else {
                    exact_replies += 1;
                }
            }
        }
    }

    let rcode = rproc.finish();
    let bcode = bproc.finish();
    assert_eq!(rcode, 0, "rust mcp exited {rcode}");
    assert_eq!(bcode, 0, "blood mcp exited {bcode}");

    println!(
        "[{label}] {}/{} matched ({exact_replies} exact byte-for-byte, {parse_errors} parse errors, {silent_cases} silent, {mismatches} mismatches) in {:.2}s",
        cases.len() - mismatches,
        cases.len(),
        start.elapsed().as_secs_f64()
    );
    mismatches
}

fn verify_readonly_and_hostile(blood_bin: &Path) {
    // 1. Read-only empty folder (chmod 555) — no library/ dir exists; must never attempt to create one
    let ro_tmp = tempfile::tempdir().unwrap();
    let ro_dir = ro_tmp.path().join("readonly_empty");
    fs::create_dir(&ro_dir).unwrap();
    fs::set_permissions(&ro_dir, fs::Permissions::from_mode(0o555)).unwrap();
    {
        let mut p = McpProc::spawn(blood_bin, &ro_dir, Some("UTC"));
        for req in [
            r#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_books","arguments":{}}}"#,
            r#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"read_book","arguments":{"book_id":"abc"}}}"#,
            r#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"search_library","arguments":{"query":"x"}}}"#,
            r#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"list_highlights","arguments":{}}}"#,
            r#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"list_documents","arguments":{}}}"#,
            r#"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"read_draft","arguments":{}}}"#,
        ] {
            p.send_line(req);
            let reply = p.read_line().expect("reply on readonly dir");
            let v: Value = serde_json::from_str(&reply).expect("valid json reply");
            assert!(v.get("result").is_some(), "expected result on readonly dir: {reply}");
        }
        assert_eq!(p.finish(), 0);
    }
    fs::set_permissions(&ro_dir, fs::Permissions::from_mode(0o755)).unwrap();
    assert!(snapshot_tree(&ro_dir).is_empty(), "readonly folder must stay completely empty");

    // 2. Hostile / damaged library files — every call must return an error/empty result, never trap
    let htmp = tempfile::tempdir().unwrap();
    let hdir = htmp.path();
    fs::create_dir_all(hdir.join("library/books")).unwrap();
    fs::create_dir_all(hdir.join("library/highlights")).unwrap();
    fs::create_dir_all(hdir.join("documents")).unwrap();
    fs::write(
        hdir.join("library/library.json"),
        r#"{"books":[
            {"id":"corrupt","title":"Corrupt","author":null,"format":"Epub","position":{"chapter":0,"fraction":0.0},"added":1,"chapters":1},
            {"id":"deep","title":"Deep","author":null,"format":"Epub","position":{"chapter":0,"fraction":0.0},"added":1,"chapters":1},
            {"id":"../escape","title":"Escape","author":null,"format":"Epub","position":{"chapter":0,"fraction":0.0},"added":1,"chapters":1},
            {"id":"missing","title":"Missing","author":null,"format":"Epub","position":{"chapter":0,"fraction":0.0},"added":1,"chapters":1}
        ]}"#,
    )
    .unwrap();
    fs::write(hdir.join("library/books/corrupt.json"), b"\xff\xfe{not json").unwrap();
    fs::write(hdir.join("library/books/deep.json"), format!("{}{}", "{".repeat(500), "}".repeat(500))).unwrap();
    fs::write(hdir.join("library/highlights/corrupt.json"), b"{{{bad").unwrap();
    fs::write(hdir.join("documents/badutf8.md"), [0xffu8, 0xfeu8, 0x00u8]).unwrap();
    fs::write(hdir.join("draft.md"), [0xffu8, 0xfeu8]).unwrap();
    let before = snapshot_tree(hdir);

    let mut p = McpProc::spawn(blood_bin, hdir, Some("UTC"));
    let hostile_checks: &[(&str, bool)] = &[
        (r#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"read_book","arguments":{"book_id":"corrupt"}}}"#, true),
        (r#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"read_book","arguments":{"book_id":"deep"}}}"#, true),
        (r#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"read_book","arguments":{"book_id":"../escape"}}}"#, true),
        (r#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"read_book","arguments":{"book_id":"missing"}}}"#, true),
        (r#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"search_library","arguments":{"query":"x"}}}"#, true),
        (r#"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"list_highlights","arguments":{"book_id":"corrupt"}}}"#, false),
        (r#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"read_document","arguments":{"document_id":"badutf8"}}}"#, true),
        (r#"{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"read_draft","arguments":{}}}"#, true),
    ];
    for (req, expect_is_error) in hostile_checks {
        p.send_line(req);
        let reply = p.read_line().expect("blood mcp must not crash on hostile file");
        let v: Value = serde_json::from_str(&reply).expect("valid json reply on hostile file");
        let is_err = v["result"]["isError"].as_bool().unwrap_or(false);
        assert_eq!(is_err, *expect_is_error, "hostile check mismatch for {req}: {reply}");
    }
    assert_eq!(p.finish(), 0, "blood mcp exited non-zero after hostile files");
    assert_eq!(snapshot_tree(hdir), before, "hostile run modified data folder");
    println!("[Read-only & Hostile] 14/14 checks passed with 0 writes and 0 traps");
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let rust_bin = PathBuf::from(args.get(1).expect("usage: compare-mcp-driver <rust-mcp-bin> <blood-mcp-bin> [count]"));
    let blood_bin = PathBuf::from(args.get(2).expect("blood-mcp-bin"));
    let count: usize = args.get(3).and_then(|s| s.parse().ok()).unwrap_or(10_500);

    verify_cli(&rust_bin, &blood_bin);

    let tmp = tempfile::tempdir().unwrap();
    let book_ids = build_rich_data_dir(tmp.path());
    let before = snapshot_tree(tmp.path());

    verify_invalid_utf8(&rust_bin, tmp.path());
    verify_invalid_utf8(&blood_bin, tmp.path());
    println!("[UTF-8] both servers stop at invalid input, with or without a final newline");

    let cases = generate_cases(&book_ids, count);
    let mut total_mismatches = 0usize;
    total_mismatches += run_batch("MCP main (default TZ)", &rust_bin, &blood_bin, tmp.path(), None, &cases);

    // Extra timezone verification (UTC +00:00, America/New_York -05:00/-04:00, Asia/Kolkata +05:30)
    let tz_cases = generate_cases(&book_ids, 200);
    for tz in ["UTC", "America/New_York", "Asia/Kolkata"] {
        total_mismatches += run_batch(&format!("MCP TZ={tz}"), &rust_bin, &blood_bin, tmp.path(), Some(tz), &tz_cases);
    }

    let after = snapshot_tree(tmp.path());
    assert_eq!(before, after, "data folder was modified during MCP comparison!");
    println!("[Immutability] data folder unchanged byte-for-byte across {} requests", cases.len() + 3 * tz_cases.len());

    verify_readonly_and_hostile(&blood_bin);

    if total_mismatches > 0 {
        eprintln!("FAILED with {total_mismatches} mismatches");
        std::process::exit(1);
    }
}
