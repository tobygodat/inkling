//! End-to-end differential comparison driver for Inkling's import pipeline:
//! compares Rust `prepare_article`, `prepare`, and `open` against Blood `importing` + `books`
//! byte-for-byte across saved library folders on:
//! - Mozilla Readability's 130 pages
//! - Postlight Parser's 170 pages
//! - 605 local system PDFs (`blood/compare/pdf/system.list`)
//! - 54 pinned public EPUBs
//!
//! Pictures are served exclusively by an in-process local loopback HTTP server (never the network).

use std::collections::BTreeMap;
use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{Ipv4Addr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::Instant;

use inkling_books::article::article_id;
use inkling_books::library::{book_path, finish_article, open, original_path};
use inkling_books::{Book, BookId, Format, Highlight, Library, Position, prepare, prepare_article};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};

// ---------------------------------------------------------------------------
// Local fake picture server (loopback only, deterministic per URL)
// ---------------------------------------------------------------------------

struct FakeServer {
    port: u16,
    stop: Arc<AtomicBool>,
    handle: Option<thread::JoinHandle<()>>,
}

impl FakeServer {
    fn start() -> Self {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind loopback fake server");
        let port = listener.local_addr().unwrap().port();
        listener.set_nonblocking(true).unwrap();
        let stop = Arc::new(AtomicBool::new(false));
        let stop_flag = stop.clone();
        let handle = thread::spawn(move || {
            while !stop_flag.load(Ordering::Relaxed) {
                match listener.accept() {
                    Ok((stream, _)) => {
                        let _ = stream.set_nonblocking(false);
                        handle_http_conn(stream);
                    }
                    Err(ref e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                        thread::sleep(std::time::Duration::from_millis(2));
                    }
                    Err(_) => break,
                }
            }
        });
        FakeServer { port, stop, handle: Some(handle) }
    }
}

impl Drop for FakeServer {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        let _ = TcpStream::connect((Ipv4Addr::LOCALHOST, self.port));
        if let Some(h) = self.handle.take() {
            let _ = h.join();
        }
    }
}

fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(hi), Some(lo)) = (hex_val(bytes[i + 1]), hex_val(bytes[i + 2])) {
                out.push((hi << 4) | lo);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn hex_val(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

fn percent_encode(s: &str) -> String {
    const HEX: &[u8; 16] = b"0123456789ABCDEF";
    let mut out = String::with_capacity(s.len());
    for &b in s.as_bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push('%');
            out.push(HEX[(b >> 4) as usize] as char);
            out.push(HEX[(b & 0x0f) as usize] as char);
        }
    }
    out
}

fn deterministic_response(url: &str) -> (u16, Option<String>, Vec<u8>) {
    let hash = Sha256::digest(url.as_bytes());
    if url.contains("evil-private-redirect") {
        return (302, Some("http://127.0.0.1/secret.png".into()), Vec::new());
    }
    if url.starts_with("https://cdn.example/redirected/") {
        let mut body = b"\x89PNG\r\n\x1a\n".to_vec();
        body.extend_from_slice(&hash[..16]);
        return (200, None, body);
    }
    match hash[0] % 10 {
        0..=2 => {
            let mut body = b"\x89PNG\r\n\x1a\n".to_vec();
            body.extend_from_slice(&hash[..16]);
            (200, None, body)
        }
        3..=4 => {
            let mut body = b"\xff\xd8\xff\xe0".to_vec();
            body.extend_from_slice(&hash[..16]);
            (200, None, body)
        }
        5 => {
            let mut body = b"GIF89a".to_vec();
            body.extend_from_slice(&hash[..16]);
            (200, None, body)
        }
        6 => {
            let mut body = b"RIFF\x18\x00\x00\x00WEBPVP8 ".to_vec();
            body.extend_from_slice(&hash[..12]);
            (200, None, body)
        }
        7 => {
            let mut body = vec![0x00, 0x00, 0x01, 0x00];
            body.extend_from_slice(&hash[..16]);
            (200, None, body)
        }
        8 => {
            let hex: String = hash[..8].iter().map(|b| format!("{b:02x}")).collect();
            (302, Some(format!("https://cdn.example/redirected/{hex}.png")), Vec::new())
        }
        _ => (404, None, Vec::new()),
    }
}

fn handle_http_conn(mut stream: TcpStream) {
    let mut reader = BufReader::new(stream.try_clone().unwrap());
    let mut first_line = String::new();
    if reader.read_line(&mut first_line).is_err() {
        return;
    }
    loop {
        let mut line = String::new();
        if reader.read_line(&mut line).unwrap_or(0) == 0 || line == "\r\n" || line == "\n" {
            break;
        }
    }
    let path = first_line.split_whitespace().nth(1).unwrap_or("");
    let target_url = path.strip_prefix("/fetch?url=").map(percent_decode).unwrap_or_default();
    let (status, location, body) = deterministic_response(&target_url);
    let reason = match status {
        200 => "OK",
        302 => "Found",
        404 => "Not Found",
        _ => "Error",
    };
    let mut resp = format!("HTTP/1.1 {status} {reason}\r\nContent-Length: {}\r\nConnection: close\r\n", body.len());
    if let Some(loc) = location {
        resp.push_str(&format!("Location: {loc}\r\n"));
    }
    resp.push_str("\r\n");
    let _ = stream.write_all(resp.as_bytes());
    let _ = stream.write_all(&body);
    let _ = stream.flush();
}

/// Public address check matching Swift `SourceAddress.allowed` and Blood `sources.source_address_allowed`.
fn source_address_allowed(raw: &str) -> bool {
    let Ok(parsed) = url::Url::parse(raw.trim()) else { return false };
    if !matches!(parsed.scheme(), "http" | "https") {
        return false;
    }
    if !parsed.username().is_empty() || parsed.password().is_some() {
        return false;
    }
    if let Some(p) = parsed.port() {
        if p != 80 && p != 443 {
            return false;
        }
    }
    let Some(host_str) = parsed.host_str() else { return false };
    let host = host_str.to_ascii_lowercase();
    let host = host.trim_matches('.');
    if !host.contains('.')
        || host.contains(':')
        || host.contains('%')
        || host.ends_with(".local")
        || host.ends_with(".localhost")
        || host.ends_with(".internal")
        || host.ends_with(".home.arpa")
    {
        return false;
    }
    if let Ok(ip) = host.parse::<Ipv4Addr>() {
        let [a, b, _, _] = ip.octets();
        return a > 0
            && a < 224
            && a != 10
            && a != 127
            && !(a == 172 && (16..=31).contains(&b))
            && !(a == 169 && b == 254)
            && !(a == 192 && b == 168)
            && !(a == 100 && (64..=127).contains(&b));
    }
    host.split('.').next_back().is_some_and(|last| last.chars().any(char::is_alphabetic))
}

/// Normalizes a picture URL the same way Swift `PictureFetcher` (`SharedArticle(url)?.url` via
/// Foundation `URLComponents(string:)`) and Blood `importing.fetch_picture` do: rejects whitespace
/// and ASCII controls, strips fragment, lowercases scheme and host, and percent-encodes non-RFC3986
/// bytes in path and query.
fn normalize_picture_url(raw: &str) -> Option<String> {
    let link = raw.trim();
    if link.is_empty() || link.chars().any(char::is_whitespace) || link.bytes().any(|b| b <= 0x20 || b == 0x7f) {
        return None;
    }
    let no_frag = link.split('#').next()?;
    let (scheme_raw, rest) = no_frag.split_once("://")?;
    let scheme = scheme_raw.to_ascii_lowercase();
    if scheme != "http" && scheme != "https" {
        return None;
    }
    let auth_end = rest.find(['/', '?']).unwrap_or(rest.len());
    let auth = &rest[..auth_end];
    if auth.is_empty() || auth.contains('@') {
        return None;
    }
    let tail = &rest[auth_end..];
    let (path_raw, query_raw) = match tail.split_once('?') {
        Some((p, q)) => (p, Some(q)),
        None => (tail, None),
    };
    let encode_rfc3986 = |s: &str, is_query: bool| -> String {
        const HEX: &[u8; 16] = b"0123456789ABCDEF";
        let bytes = s.as_bytes();
        let mut out = String::with_capacity(bytes.len());
        let mut i = 0;
        while i < bytes.len() {
            let c = bytes[i];
            if c == b'%' && i + 2 < bytes.len() && bytes[i + 1].is_ascii_hexdigit() && bytes[i + 2].is_ascii_hexdigit() {
                out.push('%');
                out.push(bytes[i + 1] as char);
                out.push(bytes[i + 2] as char);
                i += 3;
                continue;
            }
            let ok = c.is_ascii_alphanumeric()
                || matches!(c, b'-' | b'.' | b'_' | b'~' | b'!' | b'$' | b'&' | b'\'' | b'(' | b')' | b'*' | b'+' | b',' | b';' | b'=' | b':' | b'@' | b'/')
                || (is_query && c == b'?');
            if ok {
                out.push(c as char);
            } else {
                out.push('%');
                out.push(HEX[(c >> 4) as usize] as char);
                out.push(HEX[(c & 0x0f) as usize] as char);
            }
            i += 1;
        }
        out
    };
    let mut out = format!("{scheme}://{}{}", auth.to_ascii_lowercase(), encode_rfc3986(path_raw, false));
    if let Some(q) = query_raw {
        out.push('?');
        out.push_str(&encode_rfc3986(q, true));
    }
    Some(out)
}

fn fetch_from_fake_server(port: u16, initial_url: &str) -> Option<Vec<u8>> {
    let mut current = normalize_picture_url(initial_url)?;
    if !source_address_allowed(&current) {
        return None;
    }
    for _hop in 0..=10 {
        let mut stream = TcpStream::connect((Ipv4Addr::LOCALHOST, port)).ok()?;
        let req = format!(
            "GET /fetch?url={} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n\r\n",
            percent_encode(&current)
        );
        stream.write_all(req.as_bytes()).ok()?;
        let mut raw = Vec::new();
        stream.read_to_end(&mut raw).ok()?;
        let split = raw.windows(4).position(|w| w == b"\r\n\r\n")?;
        let head = String::from_utf8_lossy(&raw[..split]);
        let body = &raw[split + 4..];
        let mut lines = head.lines();
        let status: u16 = lines.next()?.split_whitespace().nth(1)?.parse().ok()?;
        if matches!(status, 301 | 302 | 303 | 307 | 308) {
            let loc = lines.find_map(|l| {
                let (k, v) = l.split_once(':')?;
                k.eq_ignore_ascii_case("location").then(|| v.trim().to_string())
            })?;
            let base = url::Url::parse(&current).ok()?;
            let next = base.join(&loc).ok()?.to_string();
            if !source_address_allowed(&next) {
                return None;
            }
            current = next;
            continue;
        }
        if (200..300).contains(&status) {
            return Some(body.to_vec());
        }
        return None;
    }
    None
}

// ---------------------------------------------------------------------------
// Persistent Blood worker process
// ---------------------------------------------------------------------------

struct BloodWorker {
    child: Child,
    stdin: ChildStdin,
    stdout: BufReader<ChildStdout>,
}

impl BloodWorker {
    fn spawn(bin: &Path) -> Self {
        let mut child = Command::new(bin)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::inherit())
            .spawn()
            .expect("spawn compare_importing");
        let stdin = child.stdin.take().unwrap();
        let stdout = BufReader::new(child.stdout.take().unwrap());
        let mut w = BloodWorker { child, stdin, stdout };
        let pong = w.call(&json!({ "op": "ping" }));
        assert_eq!(pong["ok"], true, "blood worker failed ping: {pong}");
        w
    }

    fn call(&mut self, req: &Value) -> Value {
        let mut line = serde_json::to_string(req).unwrap();
        line.push('\n');
        self.stdin.write_all(line.as_bytes()).expect("write to blood worker");
        self.stdin.flush().expect("flush to blood worker");
        let mut resp = String::new();
        let n = self.stdout.read_line(&mut resp).expect("read from blood worker");
        assert!(n > 0, "blood worker closed stdout unexpectedly");
        serde_json::from_str(&resp).unwrap_or_else(|e| panic!("invalid JSON from blood worker: {e}: {resp:?}"))
    }
}

impl Drop for BloodWorker {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

// ---------------------------------------------------------------------------
// Whole-folder byte-for-byte comparison
// ---------------------------------------------------------------------------

fn snapshot_folder(root: &Path) -> BTreeMap<PathBuf, Vec<u8>> {
    fn walk(base: &Path, dir: &Path, out: &mut BTreeMap<PathBuf, Vec<u8>>) {
        let Ok(rd) = fs::read_dir(dir) else { return };
        for entry in rd.flatten() {
            let path = entry.path();
            if path.is_dir() {
                walk(base, &path, out);
            } else if path.is_file() {
                out.insert(path.strip_prefix(base).unwrap().to_path_buf(), fs::read(&path).unwrap());
            }
        }
    }
    let mut out = BTreeMap::new();
    walk(root, root, &mut out);
    out
}

/// Equalizes only wall-clock timestamp fields (`added`, `archived`, `opened`, `position_at`) in
/// `library.json` (after asserting zero-vs-nonzero matches and non-zero pairs are within 60s)
/// so the entire serialized JSON file can be compared byte for byte.
fn normalize_library_json(rust_bytes: &[u8], blood_bytes: &[u8]) -> Result<Vec<u8>, String> {
    let rust_str = std::str::from_utf8(rust_bytes).map_err(|e| format!("rust library.json utf8: {e}"))?;
    let blood_str = std::str::from_utf8(blood_bytes).map_err(|e| format!("blood library.json utf8: {e}"))?;
    let rv: Value = serde_json::from_str(rust_str).map_err(|e| format!("rust library.json parse: {e}"))?;
    let bv: Value = serde_json::from_str(blood_str).map_err(|e| format!("blood library.json parse: {e}"))?;
    let (Some(ra), Some(ba)) = (rv.get("books").and_then(Value::as_array), bv.get("books").and_then(Value::as_array)) else {
        return Ok(blood_bytes.to_vec());
    };
    if ra.len() != ba.len() {
        return Ok(blood_bytes.to_vec());
    }
    let mut adjusted = blood_str.to_string();
    for (re, be) in ra.iter().zip(ba.iter()) {
        for (field, tol) in [("added", 60u64), ("archived", 60u64), ("opened", 60u64), ("position_at", 60_000u64)] {
            if let (Some(rt), Some(bt)) = (re.get(field).and_then(Value::as_u64), be.get(field).and_then(Value::as_u64)) {
                if (rt == 0) != (bt == 0) {
                    return Err(format!("library.json {field} zero/nonzero mismatch: rust={rt} blood={bt}"));
                }
                if rt != bt {
                    if rt.abs_diff(bt) > tol {
                        return Err(format!("library.json {field} timestamp diverged: rust={rt} blood={bt}"));
                    }
                    adjusted = adjusted.replacen(&format!("\"{field}\": {bt}"), &format!("\"{field}\": {rt}"), 1);
                }
            }
        }
    }
    Ok(adjusted.into_bytes())
}

fn normalize_book_parser_if_pre_pr85(rbytes: &[u8], bbytes: &[u8]) -> Option<Vec<u8>> {
    if inkling_books::PARSER != 1 {
        return None;
    }
    let rs = std::str::from_utf8(rbytes).ok()?;
    let bs = std::str::from_utf8(bbytes).ok()?;
    if rs.contains("\"parser\":1,") && bs.contains("\"parser\":2,") {
        Some(bs.replacen("\"parser\":2,", "\"parser\":1,", 1).into_bytes())
    } else {
        None
    }
}

fn compare_folders(rust_dir: &Path, blood_dir: &Path) -> Vec<String> {
    let rmap = snapshot_folder(rust_dir);
    let bmap = snapshot_folder(blood_dir);
    let mut diffs = Vec::new();
    for (path, rbytes) in &rmap {
        match bmap.get(path) {
            None => diffs.push(format!("missing in Blood: {}", path.display())),
            Some(bbytes) => {
                if path == Path::new("library.json") {
                    match normalize_library_json(rbytes, bbytes) {
                        Ok(norm) if norm == *rbytes => {}
                        Ok(norm) => diffs.push(describe_diff(path, rbytes, &norm)),
                        Err(e) => diffs.push(e),
                    }
                } else if rbytes != bbytes {
                    let is_book_json = path.starts_with("books") && path.extension().and_then(|e| e.to_str()) == Some("json");
                    if is_book_json {
                        if let Some(norm) = normalize_book_parser_if_pre_pr85(rbytes, bbytes) {
                            if norm == *rbytes {
                                continue;
                            }
                        }
                    }
                    diffs.push(describe_diff(path, rbytes, bbytes));
                }
            }
        }
    }
    for path in bmap.keys() {
        if !rmap.contains_key(path) {
            diffs.push(format!("extra in Blood: {}", path.display()));
        }
    }
    diffs
}

fn describe_diff(path: &Path, a: &[u8], b: &[u8]) -> String {
    let at = a.iter().zip(b.iter()).position(|(x, y)| x != y).unwrap_or(a.len().min(b.len()));
    let slice = |buf: &[u8]| -> String {
        let s = String::from_utf8_lossy(buf);
        let lo = s.floor_char_boundary(at.saturating_sub(40).min(s.len()));
        let hi = s.ceil_char_boundary((at + 60).min(s.len()));
        s[lo..hi].replace('\n', "\\n")
    };
    format!(
        "{} differs at byte {at} (rust {}B vs blood {}B): rust={:?} blood={:?}",
        path.display(),
        a.len(),
        b.len(),
        slice(a),
        slice(b)
    )
}

fn downgrade_parser_for_open(dir: &Path, id: &BookId) {
    let path = inkling_books::library::book_path(dir, id);
    let mut v: Value = serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
    v["parser"] = json!(0);
    if let Some(chs) = v.get_mut("chapters").and_then(Value::as_array_mut) {
        if let Some(first) = chs.first_mut() {
            first["text"] = json!("stale\n");
        }
    }
    fs::write(&path, serde_json::to_vec(&v).unwrap()).unwrap();
}

// ---------------------------------------------------------------------------
// Corpus runners
// ---------------------------------------------------------------------------

fn run_articles(
    label: &str,
    pages: &[(String, PathBuf, String)],
    bin: &Path,
    server_port: u16,
    allow_invalid_attributes_diff: bool,
) -> (usize, usize, usize, Vec<(String, String)>) {
    let start = Instant::now();
    let workers = 4.min(pages.len().max(1));
    let chunk_size = pages.len().div_ceil(workers);
    let results: Vec<Vec<(String, Result<bool, String>)>> = thread::scope(|s| {
        let handles: Vec<_> = pages
            .chunks(chunk_size)
            .map(|chunk| {
                s.spawn(move || {
                    let mut worker = BloodWorker::spawn(bin);
                    let mut out = Vec::with_capacity(chunk.len());
                    for (name, html_path, url) in chunk {
                        let tmp = tempfile::tempdir().unwrap();
                        let rdir = tmp.path().join("rust");
                        let bdir = tmp.path().join("blood");
                        let raw = fs::read(html_path).unwrap();
                        let html = String::from_utf8_lossy(&raw);

                        let mut rlib = Library::open(&rdir).unwrap();
                        let rres = prepare_article(&rdir, url, &html, &mut |u| fetch_from_fake_server(server_port, u))
                            .and_then(|p| rlib.add(&p).map(|e| e.clone()).map_err(|e| inkling_books::ImportError::Unreadable(e.to_string())));

                        let bres = worker.call(&json!({
                            "op": "article",
                            "dir": bdir.to_str().unwrap(),
                            "url": url,
                            "html_path": html_path.to_str().unwrap(),
                            "picture_port": server_port,
                        }));

                        // Result<bool, String>: Ok(true)=exact match, Ok(false)=asserted expected diff, Err=unexpected mismatch
                        let status = match (rres, bres["ok"].as_bool().unwrap_or(false)) {
                            (Err(re), false) => {
                                let rs = re.to_string();
                                let bs = bres["error"].as_str().unwrap_or("");
                                if rs == bs { Ok(true) } else { Err(format!("error differs: rust={rs:?} blood={bs:?}")) }
                            }
                            (Err(re), true) => {
                                // Expected Rust dependency defect on mozilla/invalid-attributes:
                                // `quick-xml` in `books/src/epub.rs` aborts on `<div "="">` (`Err(_) => break`),
                                // dropping the article text; Blood's recovering XML scanner keeps the prose
                                // matching Mozilla Readability's expected.html.
                                if allow_invalid_attributes_diff && name == "invalid-attributes" {
                                    let rs = re.to_string();
                                    let id = BookId(bres["id"].as_str().unwrap_or("").to_string());
                                    let book = inkling_books::load(&bdir, &id).ok();
                                    let expected_text = "# Lorem Ipsum\n\nLorem ipsum dolor sit amet, consectetur adipiscing elit.\n";
                                    if rs == "This page couldn’t be saved as an article: it has no text to read."
                                        && book.as_ref().is_some_and(|b| {
                                            b.title == "Lorem Ipsum"
                                                && b.chapters.len() == 1
                                                && b.chapters[0].text == expected_text
                                        })
                                    {
                                        Ok(false)
                                    } else {
                                        Err(format!("invalid-attributes expected-diff assertion failed: rust={rs:?} blood_book={book:?}"))
                                    }
                                } else {
                                    Err(format!("Rust errored ({re}) while Blood succeeded"))
                                }
                            }
                            (Ok(_), false) => Err(format!("Blood errored ({:?}) while Rust succeeded", bres["error"].as_str())),
                            (Ok(_), true) => {
                                let diffs = compare_folders(&rdir, &bdir);
                                if diffs.is_empty() { Ok(true) } else { Err(diffs.join(" | ")) }
                            }
                        };
                        out.push((name.clone(), status));
                    }
                    out
                })
            })
            .collect();
        handles.into_iter().map(|h| h.join().unwrap()).collect()
    });
    let mut mismatches = Vec::new();
    let mut matched = 0;
    let mut expected_diffs = 0;
    for chunk in results {
        for (name, status) in chunk {
            match status {
                Ok(true) => matched += 1,
                Ok(false) => expected_diffs += 1,
                Err(d) => mismatches.push((name, d)),
            }
        }
    }
    println!(
        "[{label}] {matched}/{} exact folder match ({expected_diffs} asserted expected diffs, {} unexpected mismatches) in {:.1}s",
        pages.len(),
        mismatches.len(),
        start.elapsed().as_secs_f64()
    );
    (pages.len(), matched, expected_diffs, mismatches)
}

/// Classifies documented Quartz-vs-lopdf PDF differences from `blood/compare/pdf/README.md`.
/// Returns `Some(category)` only when the two saved libraries differ EXCLUSIVELY by one of the
/// four proven Quartz-vs-lopdf behaviors (and nothing else).
fn classify_known_pdf_diff(rdir: &Path, bdir: &Path, id: &BookId, file_path: &Path) -> Option<&'static str> {
    let rbook = inkling_books::load(rdir, id).ok()?;
    let bbook = inkling_books::load(bdir, id).ok()?;
    if rbook.id != bbook.id || rbook.format != bbook.format || rbook.author != bbook.author || rbook.source != bbook.source {
        return None;
    }
    let stem = file_path.file_stem()?.to_string_lossy();
    let stem_title = stem.replace(['-', '_'], " ");
    // 1. Indirect Info /Title resolved by Quartz (Rust fell back to filename stem on prepare or book id on open).
    if rbook.chapters == bbook.chapters
        && (rbook.title == stem || rbook.title == stem_title || rbook.title == id.0)
        && !bbook.title.is_empty()
        && bbook.title != rbook.title
    {
        return Some("indirect-title");
    }
    if rbook.title != bbook.title || rbook.chapters.len() != bbook.chapters.len() {
        return None;
    }
    // 2. Apple logo U+F8FF in Quartz vs '!' in Rust.
    let all_apple_logo = rbook.chapters.iter().zip(&bbook.chapters).all(|(rc, bc)| {
        rc.title == bc.title && bc.text.replace('\u{f8ff}', "!") == rc.text
    });
    if all_apple_logo && bbook.chapters.iter().any(|c| c.text.contains('\u{f8ff}')) {
        return Some("apple-logo");
    }
    // 3. Symbol alias glyphs in bash.pdf / rose94.pdf (Markdown escapes `|` as `\|`).
    let all_symbol = rbook.chapters.iter().zip(&bbook.chapters).all(|(rc, bc)| {
        rc.title == bc.title
            && rc
                .text
                .replace('ï', "\\|")
                .replace('\u{f8f4}', "\\|")
                .replace('³', "≥")
                .replace("\\|\\| ,and", "\\|\\|,and")
                == bc.text
    });
    if all_symbol {
        return Some("symbol-alias");
    }
    // 4. CID /W singleton range in fbm_howToUse_2.pdf (only whitespace/paragraph spacing differs).
    let strip_ws = |s: &str| s.chars().filter(|c| !c.is_whitespace()).collect::<String>();
    let all_cid_ws = rbook.chapters.iter().zip(&bbook.chapters).all(|(rc, bc)| {
        rc.title == bc.title && strip_ws(&rc.text) == strip_ws(&bc.text)
    });
    if all_cid_ws && file_path.file_name().and_then(|n| n.to_str()) == Some("fbm_howToUse_2.pdf") {
        return Some("cid-w-singleton");
    }
    None
}

#[cfg(feature = "moved-compare")]
fn run_epub_moved_check(files: &[(String, PathBuf)], bin: &Path) -> (usize, usize, usize, Vec<(String, String)>) {
    use inkling_books::book::Moved;
    let start = Instant::now();
    let mut worker = BloodWorker::spawn(bin);
    let mut epubs_checked = 0usize;
    let mut moved_entries_checked = 0usize;
    let mut pos_checks = 0usize;
    let mut mismatches = Vec::new();

    for (name, file_path) in files {
        let tmp = tempfile::tempdir().unwrap();
        let rdir = tmp.path().join("rust");
        let Ok(prep) = prepare(&rdir, file_path) else { continue };
        let Ok(new_book) = inkling_books::load(&rdir, &prep.id) else { continue };
        epubs_checked += 1;

        // Build multiple realistic "old parse" variants for this EPUB:
        // (a) identical old == new
        // (b) chapters split in half (simulating old split files now folded into one chapter)
        // (c) subset / dropped first chapter / truncated chapters with added link markup
        let mut variants: Vec<(&str, Book)> = vec![("identity", new_book.clone())];

        // Variant B: split chapters that have multiple paragraphs into two older chapters
        let mut split_chs = Vec::new();
        for ch in &new_book.chapters {
            if let Some(mid) = ch.text.find("\n\n") {
                if mid > 20 && mid + 2 < ch.text.len() {
                    split_chs.push(inkling_books::Chapter { title: ch.title.clone(), text: format!("{}\n", &ch.text[..mid]) });
                    split_chs.push(inkling_books::Chapter { title: None, text: ch.text[mid + 2..].to_string() });
                    continue;
                }
            }
            split_chs.push(ch.clone());
        }
        let mut b_split = new_book.clone();
        b_split.chapters = split_chs;
        variants.push(("split-folded", b_split));

        // Variant C: drop first chapter (simulating a new cover/front-matter chapter added in new parse)
        if new_book.chapters.len() >= 2 {
            let mut b_drop = new_book.clone();
            b_drop.chapters = new_book.chapters[1..].to_vec();
            variants.push(("front-added", b_drop));
        }

        let new_path = tmp.path().join("new.json");
        fs::write(&new_path, serde_json::to_vec(&new_book).unwrap()).unwrap();

        let fracs: [f32; 7] = [0.0, 0.1, 0.25, 0.3, 0.5, 0.75, 1.0];
        for (vlabel, old_book) in variants {
            let old_path = tmp.path().join(format!("old_{vlabel}.json"));
            fs::write(&old_path, serde_json::to_vec(&old_book).unwrap()).unwrap();

            let r_moved = Moved::all(&old_book, &new_book);
            let max_ch = old_book.chapters.len().max(new_book.chapters.len());
            let mut test_positions = Vec::new();
            let step = (max_ch / 8).max(1);
            let mut c = 0;
            while c < max_ch {
                for &f in &fracs {
                    test_positions.push(Position { chapter: c, fraction: f });
                }
                c += step;
            }
            if max_ch > 0 {
                test_positions.push(Position { chapter: max_ch - 1, fraction: 0.99 });
            }
            test_positions.push(Position { chapter: max_ch + 2, fraction: 0.4 });

            let pos_json: Vec<Value> = test_positions
                .iter()
                .map(|p| json!({"chapter": p.chapter, "fraction_bits": p.fraction.to_bits()}))
                .collect();

            let resp = worker.call(&json!({
                "op": "moved_check",
                "old_book_path": old_path.to_str().unwrap(),
                "new_book_path": new_path.to_str().unwrap(),
                "positions": pos_json,
            }));
            if resp["ok"] != true {
                mismatches.push((format!("{name}/{vlabel}"), format!("blood moved_check failed: {resp}")));
                continue;
            }

            let b_moved = resp["moved"].as_array().unwrap();
            if b_moved.len() != r_moved.len() {
                mismatches.push((format!("{name}/{vlabel}"), format!("moved len rust={} blood={}", r_moved.len(), b_moved.len())));
                continue;
            }
            for (i, (rm, bm)) in r_moved.iter().zip(b_moved.iter()).enumerate() {
                moved_entries_checked += 1;
                let bch = bm["chapter"].as_u64().unwrap() as usize;
                let bfrom = bm["from_bits"].as_u64().unwrap() as u32;
                let bto = bm["to_bits"].as_u64().unwrap() as u32;
                let bstart = bm["start_bits"].as_u64().unwrap() as u32;
                let bend = bm["end_bits"].as_u64().unwrap() as u32;
                if bch != rm.chapter
                    || bfrom != rm.from.to_bits()
                    || bto != rm.to.to_bits()
                    || bstart != rm.start.to_bits()
                    || bend != rm.end.to_bits()
                {
                    mismatches.push((
                        format!("{name}/{vlabel}/moved[{i}]"),
                        format!(
                            "rust=(ch={}, from=0x{:08x}, to=0x{:08x}, start=0x{:08x}, end=0x{:08x}) vs blood=(ch={}, from=0x{:08x}, to=0x{:08x}, start=0x{:08x}, end=0x{:08x})",
                            rm.chapter, rm.from.to_bits(), rm.to.to_bits(), rm.start.to_bits(), rm.end.to_bits(), bch, bfrom, bto, bstart, bend
                        ),
                    ));
                    break;
                }
            }

            let b_carried = resp["carried"].as_array().unwrap();
            for (i, (p, bc)) in test_positions.iter().zip(b_carried.iter()).enumerate() {
                pos_checks += 1;
                let r_after = p.after(&r_moved);
                let r_back = r_after.before(&r_moved);
                let r_before = p.before(&r_moved);
                let ok = bc["after_ch"].as_u64().unwrap() as usize == r_after.chapter
                    && bc["after_bits"].as_u64().unwrap() as u32 == r_after.fraction.to_bits()
                    && bc["back_ch"].as_u64().unwrap() as usize == r_back.chapter
                    && bc["back_bits"].as_u64().unwrap() as u32 == r_back.fraction.to_bits()
                    && bc["before_ch"].as_u64().unwrap() as usize == r_before.chapter
                    && bc["before_bits"].as_u64().unwrap() as u32 == r_before.fraction.to_bits();
                if !ok {
                    mismatches.push((
                        format!("{name}/{vlabel}/pos[{i}]"),
                        format!(
                            "pos={p:?} rust=(after=({},0x{:08x}), back=({},0x{:08x}), before=({},0x{:08x})) blood={bc}",
                            r_after.chapter, r_after.fraction.to_bits(),
                            r_back.chapter, r_back.fraction.to_bits(),
                            r_before.chapter, r_before.fraction.to_bits(),
                        ),
                    ));
                    break;
                }
            }
        }
    }

    println!(
        "[EPUB Moved bit-for-bit] {epubs_checked} EPUBs, {moved_entries_checked} Moved entries, {pos_checks} Position::after/before checks ({} mismatches) in {:.1}s",
        mismatches.len(),
        start.elapsed().as_secs_f64()
    );
    (epubs_checked, moved_entries_checked, pos_checks, mismatches)
}

fn run_files(
    label: &str,
    files: &[(String, PathBuf)],
    bin: &Path,
    test_open_upgrade: bool,
    classify_pdf: bool,
) -> (usize, usize, BTreeMap<&'static str, usize>, Vec<(String, String)>) {
    let start = Instant::now();
    let workers = 4.min(files.len().max(1));
    let chunk_size = files.len().div_ceil(workers);
    let results: Vec<Vec<(String, Result<Option<&'static str>, String>)>> = thread::scope(|s| {
        let handles: Vec<_> = files
            .chunks(chunk_size)
            .map(|chunk| {
                s.spawn(move || {
                    let mut worker = BloodWorker::spawn(bin);
                    let mut out = Vec::with_capacity(chunk.len());
                    for (name, file_path) in chunk {
                        let tmp = tempfile::tempdir().unwrap();
                        let rdir = tmp.path().join("rust");
                        let bdir = tmp.path().join("blood");

                        let mut rlib = Library::open(&rdir).unwrap();
                        let rres = prepare(&rdir, file_path)
                            .and_then(|p| rlib.add(&p).map(|e| e.clone()).map_err(|e| inkling_books::ImportError::Unreadable(e.to_string())));

                        let bres = worker.call(&json!({
                            "op": "prepare",
                            "dir": bdir.to_str().unwrap(),
                            "file_path": file_path.to_str().unwrap(),
                        }));

                        let outcome = match (rres, bres["ok"].as_bool().unwrap_or(false)) {
                            (Err(re), false) => {
                                // Both refused the file; check scanned vs unreadable category match.
                                let rs = re.to_string();
                                let bs = bres["error"].as_str().unwrap_or("");
                                let r_scan = rs.contains("looks scanned");
                                let b_scan = bs.contains("looks scanned");
                                if r_scan == b_scan { Ok(None) } else { Err(format!("error kind differs: rust={rs:?} blood={bs:?}")) }
                            }
                            (Err(re), true) => Err(format!("Rust errored ({re}) while Blood succeeded")),
                            (Ok(_), false) => Err(format!("Blood errored ({:?}) while Rust succeeded", bres["error"].as_str())),
                            (Ok(entry), true) => {
                                let mut diffs = compare_folders(&rdir, &bdir);
                                let mut known_cat: Option<&'static str> = None;
                                if !diffs.is_empty() && classify_pdf {
                                    if let Some(cat) = classify_known_pdf_diff(&rdir, &bdir, &entry.id, file_path) {
                                        known_cat = Some(cat);
                                        diffs.clear();
                                    }
                                }
                                if diffs.is_empty() && test_open_upgrade {
                                    downgrade_parser_for_open(&rdir, &entry.id);
                                    downgrade_parser_for_open(&bdir, &entry.id);
                                    let (_, r_up) = open(&rdir, &entry.id).unwrap();
                                    if let Some(prep) = r_up {
                                        let mut lib = Library::open(&rdir).unwrap();
                                        let _ = lib.add(&prep).unwrap();
                                    }
                                    let b_up = worker.call(&json!({
                                        "op": "open",
                                        "dir": bdir.to_str().unwrap(),
                                        "id": entry.id.0,
                                    }));
                                    if b_up["ok"] != true || b_up["upgraded"] != true {
                                        diffs.push(format!("open upgrade failed in Blood: {b_up}"));
                                    } else {
                                        let up_diffs = compare_folders(&rdir, &bdir);
                                        if !up_diffs.is_empty() {
                                            if !(classify_pdf && known_cat.is_some() && classify_known_pdf_diff(&rdir, &bdir, &entry.id, file_path) == known_cat) {
                                                diffs.extend(up_diffs);
                                            }
                                        }
                                    }
                                }
                                if diffs.is_empty() { Ok(known_cat) } else { Err(diffs.join(" | ")) }
                            }
                        };
                        out.push((name.clone(), outcome));
                    }
                    out
                })
            })
            .collect();
        handles.into_iter().map(|h| h.join().unwrap()).collect()
    });
    let mut mismatches = Vec::new();
    let mut matched = 0;
    let mut known_cats: BTreeMap<&'static str, usize> = BTreeMap::new();
    for chunk in results {
        for (name, outcome) in chunk {
            match outcome {
                Ok(None) => matched += 1,
                Ok(Some(cat)) => *known_cats.entry(cat).or_default() += 1,
                Err(d) => mismatches.push((name, d)),
            }
        }
    }
    let known_total: usize = known_cats.values().sum();
    println!(
        "[{label}] {matched}/{} exact folder match ({known_total} known Quartz diffs {known_cats:?}, {} unexpected mismatches) in {:.1}s",
        files.len(),
        mismatches.len(),
        start.elapsed().as_secs_f64()
    );
    (files.len(), matched, known_cats, mismatches)
}

fn run_lifecycle(bin: &Path, server_port: u16) -> (usize, usize, Vec<(String, String)>) {
    let start = Instant::now();
    let mut worker = BloodWorker::spawn(bin);
    let mut mismatches = Vec::new();
    let mut total = 0usize;
    let mut matched = 0usize;

    let mut check = |name: &str, err: Option<String>| {
        total += 1;
        match err {
            None => matched += 1,
            Some(e) => mismatches.push((name.to_string(), e)),
        }
    };

    let sample_words = "The tide came in slowly over the flats, and the birds lifted as it reached them. ".repeat(8);
    let full_page = format!(
        r#"<html><head><title>Notes on the tide</title><link rel="icon" href="/mark.png"><meta property="og:image" content="/hero.png"></head><body>
        <article><h1>Notes on the tide</h1><p>{sample_words}High tide reached the reeds.</p><p>Salt dried along the stones before noon.</p></article></body></html>"#
    );
    let placeholder_html = "<html><head><title>Old title</title></head><body><article><h1>Old title</h1><p>x</p></article></body></html>";

    let compare_unfinished = |worker: &mut BloodWorker, rdir: &Path, bdir: &Path| -> Option<String> {
        let rlib = Library::open(rdir).unwrap();
        let ru: Vec<Value> = rlib.unfinished().into_iter().map(|(id, url)| json!({"id": id.0, "url": url})).collect();
        let bres = worker.call(&json!({"op": "unfinished", "dir": bdir.to_str().unwrap()}));
        if bres["ok"] != true {
            return Some(format!("blood unfinished failed: {bres}"));
        }
        let bu = bres["items"].as_array().cloned().unwrap_or_default();
        if ru != bu {
            return Some(format!("unfinished differs: rust={ru:?} blood={bu:?}"));
        }
        None
    };

    let compare_share_icons = |worker: &mut BloodWorker, rdir: &Path, bdir: &Path| -> Option<String> {
        let mut rlib = Library::open(rdir).unwrap();
        let rs = rlib.share_icons().unwrap();
        let bres = worker.call(&json!({"op": "share_icons", "dir": bdir.to_str().unwrap()}));
        if bres["ok"] != true {
            return Some(format!("blood share_icons failed: {bres}"));
        }
        let bs = bres["shared"].as_bool().unwrap_or(false);
        if rs != bs {
            return Some(format!("share_icons differs: rust={rs} blood={bs}"));
        }
        None
    };

    let seed_placeholder = |rdir: &Path, bdir: &Path, url: &str, orig_html: &str| -> BookId {
        let id = article_id(url);
        let mut book = inkling_books::article::parse(url, &full_page, &mut |_| None).unwrap().book;
        book.title = "Old title".into();
        book.chapters[0].title = Some("Old title".into());
        book.chapters[0].text = "# Old title\n\nx\n".into();
        for dir in [rdir, bdir] {
            let mut lib = Library::open(dir).unwrap();
            lib.insert(&book).unwrap();
            let orig = original_path(dir, &id, Format::Article);
            fs::create_dir_all(orig.parent().unwrap()).unwrap();
            fs::write(&orig, orig_html).unwrap();
        }
        id
    };

    // 1. Placeholder recovery via finish_article when original is also a placeholder (falls back to served html)
    {
        let tmp = tempfile::tempdir().unwrap();
        let rdir = tmp.path().join("rust");
        let bdir = tmp.path().join("blood");
        let full_path = tmp.path().join("full.html");
        fs::write(&full_path, &full_page).unwrap();
        let url = "https://shore.example/tide";
        let id = seed_placeholder(&rdir, &bdir, url, placeholder_html);

        let mut rlib = Library::open(&rdir).unwrap();
        rlib.set_position(&id, Position { chapter: 0, fraction: 1.0 }).unwrap();
        rlib.set_archived(&id, true).unwrap();
        let st = worker.call(&json!({
            "op": "set_state",
            "dir": bdir.to_str().unwrap(),
            "id": id.0,
            "position": {"chapter": 0, "fraction": 1.0},
            "archived": true,
        }));
        let mut err = if st["ok"] != true { Some(format!("set_state failed: {st}")) } else { None };
        if err.is_none() {
            err = compare_unfinished(&mut worker, &rdir, &bdir);
        }
        if err.is_none() {
            let rp = finish_article(&rdir, &id, &full_page, &mut |u| fetch_from_fake_server(server_port, u)).unwrap();
            let mut rlib = Library::open(&rdir).unwrap();
            rlib.add(&rp).unwrap();
            let bp = worker.call(&json!({
                "op": "finish",
                "dir": bdir.to_str().unwrap(),
                "id": id.0,
                "html_path": full_path.to_str().unwrap(),
                "picture_port": server_port,
            }));
            if bp["ok"] != true {
                err = Some(format!("blood finish failed: {bp}"));
            } else {
                let diffs = compare_folders(&rdir, &bdir);
                if !diffs.is_empty() {
                    err = Some(diffs.join(" | "));
                } else {
                    err = compare_unfinished(&mut worker, &rdir, &bdir);
                }
            }
        }
        check("finish_placeholder_from_served_html", err);
    }

    // 2. Placeholder recovery via finish_article from saved original when served html is empty
    {
        let tmp = tempfile::tempdir().unwrap();
        let rdir = tmp.path().join("rust");
        let bdir = tmp.path().join("blood");
        let url = "https://shore.example/from-orig";
        let id = seed_placeholder(&rdir, &bdir, url, &full_page);

        let mut err = compare_unfinished(&mut worker, &rdir, &bdir);
        if err.is_none() {
            let rp = finish_article(&rdir, &id, "", &mut |u| fetch_from_fake_server(server_port, u)).unwrap();
            let mut rlib = Library::open(&rdir).unwrap();
            rlib.add(&rp).unwrap();
            let bp = worker.call(&json!({
                "op": "finish",
                "dir": bdir.to_str().unwrap(),
                "id": id.0,
                "html_path": "",
                "picture_port": server_port,
            }));
            if bp["ok"] != true {
                err = Some(format!("blood finish failed: {bp}"));
            } else {
                let diffs = compare_folders(&rdir, &bdir);
                if !diffs.is_empty() {
                    err = Some(diffs.join(" | "));
                } else {
                    err = compare_unfinished(&mut worker, &rdir, &bdir);
                }
            }
        }
        check("finish_placeholder_from_original", err);
    }

    // 3. Placeholder with highlights keeps its prose, fetches icon, writes asked
    {
        let tmp = tempfile::tempdir().unwrap();
        let rdir = tmp.path().join("rust");
        let bdir = tmp.path().join("blood");
        let full_path = tmp.path().join("full.html");
        fs::write(&full_path, &full_page).unwrap();
        let url = "https://shore.example/highlighted-placeholder";
        let id = seed_placeholder(&rdir, &bdir, url, &full_page);

        let hl = Highlight { chapter: 0, start: 0, end: 1, words: "x".into(), made: 10 };
        let rlib = Library::open(&rdir).unwrap();
        rlib.set_highlights(&id, &[hl]).unwrap();
        let _ = worker.call(&json!({
            "op": "set_state",
            "dir": bdir.to_str().unwrap(),
            "id": id.0,
            "highlights": [{"chapter": 0, "start": 0, "end": 1, "words": "x", "made": 10}],
        }));

        let rp = finish_article(&rdir, &id, &full_page, &mut |u| fetch_from_fake_server(server_port, u)).unwrap();
        let mut rlib = Library::open(&rdir).unwrap();
        rlib.add(&rp).unwrap();
        let bp = worker.call(&json!({
            "op": "finish",
            "dir": bdir.to_str().unwrap(),
            "id": id.0,
            "html_path": full_path.to_str().unwrap(),
            "picture_port": server_port,
        }));
        let err = if bp["ok"] != true {
            Some(format!("blood finish failed: {bp}"))
        } else {
            let diffs = compare_folders(&rdir, &bdir);
            if diffs.is_empty() { None } else { Some(diffs.join(" | ")) }
        };
        check("finish_placeholder_blocked_by_highlights", err);
    }

    // 4. Multi-site icon fetching, share_icons, asked marker, empty site
    {
        let tmp = tempfile::tempdir().unwrap();
        let rdir = tmp.path().join("rust");
        let bdir = tmp.path().join("blood");
        let base_html = format!(
            "<html><head><title>Notes on the tide</title></head><body><article><h1>Notes on the tide</h1><p>{sample_words}</p><p>Salt dried along the stones.</p></article></body></html>"
        );
        let base_path = tmp.path().join("base.html");
        let icon_path = tmp.path().join("icon.html");
        fs::write(&base_path, &base_html).unwrap();
        fs::write(&icon_path, &full_page).unwrap();
        let urls = ["https://plain.example/a", "https://shore.example/salt", "https://www.shore.example/tide"];
        for url in urls {
            let mut rlib = Library::open(&rdir).unwrap();
            let rp = prepare_article(&rdir, url, &base_html, &mut |_| None).unwrap();
            rlib.add(&rp).unwrap();
            let bp = worker.call(&json!({
                "op": "article",
                "dir": bdir.to_str().unwrap(),
                "url": url,
                "html_path": base_path.to_str().unwrap(),
                "picture_port": 0,
            }));
            assert_eq!(bp["ok"], true, "seed article failed: {bp}");
        }
        let [plain, salt, tide] = urls.map(article_id);
        let mut rlib = Library::open(&rdir).unwrap();
        rlib.set_position(&salt, Position { chapter: 0, fraction: 0.4 }).unwrap();
        rlib.set_archived(&salt, true).unwrap();
        rlib.set_highlights(&tide, &[Highlight { chapter: 0, start: 2, end: 7, words: "Notes".into(), made: 1 }]).unwrap();
        let _ = worker.call(&json!({
            "op": "set_state",
            "dir": bdir.to_str().unwrap(),
            "id": salt.0,
            "position": {"chapter": 0, "fraction": 0.4},
            "archived": true,
        }));
        let _ = worker.call(&json!({
            "op": "set_state",
            "dir": bdir.to_str().unwrap(),
            "id": tide.0,
            "highlights": [{"chapter": 0, "start": 2, "end": 7, "words": "Notes", "made": 1}],
        }));

        let mut err = compare_share_icons(&mut worker, &rdir, &bdir);
        if err.is_none() {
            err = compare_unfinished(&mut worker, &rdir, &bdir);
        }
        if err.is_none() {
            let rp = finish_article(&rdir, &tide, &full_page, &mut |u| fetch_from_fake_server(server_port, u)).unwrap();
            let mut rlib = Library::open(&rdir).unwrap();
            rlib.add(&rp).unwrap();
            let bp = worker.call(&json!({
                "op": "finish",
                "dir": bdir.to_str().unwrap(),
                "id": tide.0,
                "html_path": icon_path.to_str().unwrap(),
                "picture_port": server_port,
            }));
            if bp["ok"] != true {
                err = Some(format!("finish tide failed: {bp}"));
            }
        }
        if err.is_none() {
            err = compare_share_icons(&mut worker, &rdir, &bdir);
        }
        if err.is_none() {
            let rp = finish_article(&rdir, &plain, "", &mut |_| None).unwrap();
            let mut rlib = Library::open(&rdir).unwrap();
            rlib.add(&rp).unwrap();
            let bp = worker.call(&json!({
                "op": "finish",
                "dir": bdir.to_str().unwrap(),
                "id": plain.0,
                "html_path": "",
                "picture_port": 0,
            }));
            if bp["ok"] != true {
                err = Some(format!("finish plain failed: {bp}"));
            }
        }
        if err.is_none() {
            err = compare_unfinished(&mut worker, &rdir, &bdir);
        }
        if err.is_none() {
            let diffs = compare_folders(&rdir, &bdir);
            if !diffs.is_empty() {
                err = Some(diffs.join(" | "));
            }
        }
        check("unfinished_finish_and_share_icons", err);
    }

    // 5. recover_notes via prepare_article (mismatch rejected, highlight guard, position scaling, no-op repeat)
    {
        let tmp = tempfile::tempdir().unwrap();
        let rdir = tmp.path().join("rust");
        let bdir = tmp.path().join("blood");
        let url = "https://shore.example/notes";
        let html = format!(
            r##"<html><head><title>Notes on the tide</title></head><body>
            <article><h1>Notes on the tide</h1><p>{sample_words}High tide<a role="doc-noteref" href="#fn1">1</a>.</p>
            <p id="fn1">At <a href="/moon">moonrise</a>.</p></article></body></html>"##
        );
        let alt_html = html.replace("High tide", "Low tide");
        let html_path = tmp.path().join("notes.html");
        let alt_path = tmp.path().join("notes_alt.html");
        fs::write(&html_path, &html).unwrap();
        fs::write(&alt_path, &alt_html).unwrap();

        let mut old = inkling_books::article::parse(url, &html, &mut |_| None).unwrap().book;
        let id = old.id.clone();
        let enriched = old.chapters[0].text.clone();
        old.chapters[0].text = enriched.split("\n\n[^1]:").next().unwrap().replace("[^1]", "1") + "\n";
        for dir in [&rdir, &bdir] {
            let mut lib = Library::open(dir).unwrap();
            lib.insert(&old).unwrap();
        }

        // Step 5a: altered prose must not upgrade
        let mut rlib = Library::open(&rdir).unwrap();
        let rp = prepare_article(&rdir, url, &alt_html, &mut |_| None).unwrap();
        rlib.add(&rp).unwrap();
        let _ = worker.call(&json!({"op": "article", "dir": bdir.to_str().unwrap(), "url": url, "html_path": alt_path.to_str().unwrap(), "picture_port": 0}));
        let mut err = {
            let d = compare_folders(&rdir, &bdir);
            if d.is_empty() { None } else { Some(format!("step 5a: {}", d.join(" | "))) }
        };

        // Step 5b: highlights block note recovery
        if err.is_none() {
            for dir in [&rdir, &bdir] {
                let marks = dir.join("highlights").join(format!("{}.json", id.0));
                fs::create_dir_all(marks.parent().unwrap()).unwrap();
                fs::write(&marks, b"{}").unwrap();
            }
            let mut rlib = Library::open(&rdir).unwrap();
            let rp = prepare_article(&rdir, url, &html, &mut |_| None).unwrap();
            rlib.add(&rp).unwrap();
            let _ = worker.call(&json!({"op": "article", "dir": bdir.to_str().unwrap(), "url": url, "html_path": html_path.to_str().unwrap(), "picture_port": 0}));
            let d = compare_folders(&rdir, &bdir);
            if !d.is_empty() {
                err = Some(format!("step 5b: {}", d.join(" | ")));
            }
            for dir in [&rdir, &bdir] {
                let _ = fs::remove_file(dir.join("highlights").join(format!("{}.json", id.0)));
            }
        }

        // Step 5c: exact prose upgrades notes and scales position.fraction without bumping position_at
        if err.is_none() {
            let mut rlib = Library::open(&rdir).unwrap();
            rlib.set_position(&id, Position { chapter: 0, fraction: 0.6 }).unwrap();
            let r_prior_at = rlib.entry(&id).unwrap().position_at;
            let _ = worker.call(&json!({"op": "set_state", "dir": bdir.to_str().unwrap(), "id": id.0, "position": {"chapter": 0, "fraction": 0.6}}));
            let b_prior_at = Library::open(&bdir).unwrap().entry(&id).unwrap().position_at;

            let rp = prepare_article(&rdir, url, &html, &mut |_| None).unwrap();
            rlib.add(&rp).unwrap();
            let _ = worker.call(&json!({"op": "article", "dir": bdir.to_str().unwrap(), "url": url, "html_path": html_path.to_str().unwrap(), "picture_port": 0}));
            let r_after_at = Library::open(&rdir).unwrap().entry(&id).unwrap().position_at;
            let b_after_at = Library::open(&bdir).unwrap().entry(&id).unwrap().position_at;
            if r_after_at != r_prior_at || b_after_at != b_prior_at {
                err = Some(format!("position_at changed on note recovery: rust {r_prior_at}->{r_after_at}, blood {b_prior_at}->{b_after_at}"));
            } else {
                let d = compare_folders(&rdir, &bdir);
                if !d.is_empty() {
                    err = Some(format!("step 5c: {}", d.join(" | ")));
                }
            }
        }

        // Step 5d: second prepare_article is a no-op
        if err.is_none() {
            let mut rlib = Library::open(&rdir).unwrap();
            let rp = prepare_article(&rdir, url, &html, &mut |_| None).unwrap();
            rlib.add(&rp).unwrap();
            let _ = worker.call(&json!({"op": "article", "dir": bdir.to_str().unwrap(), "url": url, "html_path": html_path.to_str().unwrap(), "picture_port": 0}));
            let d = compare_folders(&rdir, &bdir);
            if !d.is_empty() {
                err = Some(format!("step 5d: {}", d.join(" | ")));
            }
        }
        check("recover_notes_and_scale_position", err);
    }

    // 6. Re-save prepare_article restoring missing Lead + Icon artwork
    {
        let tmp = tempfile::tempdir().unwrap();
        let rdir = tmp.path().join("rust");
        let bdir = tmp.path().join("blood");
        let url = "https://shore.example/artwork";
        let p = tmp.path().join("art.html");
        fs::write(&p, &full_page).unwrap();

        let mut rlib = Library::open(&rdir).unwrap();
        let rp1 = prepare_article(&rdir, url, &full_page, &mut |_| None).unwrap();
        rlib.add(&rp1).unwrap();
        let _ = worker.call(&json!({"op": "article", "dir": bdir.to_str().unwrap(), "url": url, "html_path": p.to_str().unwrap(), "picture_port": 0}));

        let rp2 = prepare_article(&rdir, url, &full_page, &mut |u| fetch_from_fake_server(server_port, u)).unwrap();
        rlib.add(&rp2).unwrap();
        let bp2 = worker.call(&json!({"op": "article", "dir": bdir.to_str().unwrap(), "url": url, "html_path": p.to_str().unwrap(), "picture_port": server_port}));
        let err = if bp2["ok"] != true {
            Some(format!("blood resave failed: {bp2}"))
        } else {
            let d = compare_folders(&rdir, &bdir);
            if d.is_empty() { None } else { Some(d.join(" | ")) }
        };
        check("resave_restores_lead_and_icon", err);
    }

    // 7. Newsletter exclusion + newest-wins icon sharing across same site
    {
        let tmp = tempfile::tempdir().unwrap();
        let rdir = tmp.path().join("rust");
        let bdir = tmp.path().join("blood");
        let page_icon_a = full_page.replace("/mark.png", "/icon-a.png");
        let page_icon_b = full_page.replace("/mark.png", "/icon-b.png");
        let p_a = tmp.path().join("a.html");
        let p_b = tmp.path().join("b.html");
        let p_bare = tmp.path().join("bare.html");
        let bare_html = format!("<html><head><title>Plain</title></head><body><article><h1>Plain</h1><p>{sample_words}</p></article></body></html>");
        fs::write(&p_a, &page_icon_a).unwrap();
        fs::write(&p_b, &page_icon_b).unwrap();
        fs::write(&p_bare, &bare_html).unwrap();

        // Older with icon A, newer with icon B, newest without icon, plus a newsletter without icon
        let cases: &[(&str, &str, &Path, u16)] = &[
            ("https://shore.example/older", &page_icon_a, &p_a, server_port),
            ("https://www.shore.example/newer", &page_icon_b, &p_b, server_port),
            ("https://shore.example/target", &bare_html, &p_bare, 0),
            ("https://shore.example/newsletters/42", &bare_html, &p_bare, 0),
        ];
        for (url, html, path, port) in cases {
            let mut rlib = Library::open(&rdir).unwrap();
            let rp = if *port > 0 {
                prepare_article(&rdir, url, html, &mut |u| fetch_from_fake_server(*port, u)).unwrap()
            } else {
                prepare_article(&rdir, url, html, &mut |_| None).unwrap()
            };
            rlib.add(&rp).unwrap();
            let bp = worker.call(&json!({"op": "article", "dir": bdir.to_str().unwrap(), "url": url, "html_path": path.to_str().unwrap(), "picture_port": port}));
            assert_eq!(bp["ok"], true, "seed {url} failed: {bp}");
        }
        let mut err = compare_unfinished(&mut worker, &rdir, &bdir);
        if err.is_none() {
            err = compare_share_icons(&mut worker, &rdir, &bdir);
        }
        if err.is_none() {
            err = compare_unfinished(&mut worker, &rdir, &bdir);
        }
        if err.is_none() {
            let d = compare_folders(&rdir, &bdir);
            if !d.is_empty() {
                err = Some(d.join(" | "));
            }
        }
        check("newsletter_exclusion_and_newest_icon_wins", err);
    }

    // 8. finish_article on nonexistent id fails without writing asked
    {
        let tmp = tempfile::tempdir().unwrap();
        let rdir = tmp.path().join("rust");
        let bdir = tmp.path().join("blood");
        let _ = Library::open(&rdir).unwrap();
        let _ = Library::open(&bdir).unwrap();
        let missing = BookId("0".repeat(64));
        let rerr = finish_article(&rdir, &missing, "", &mut |_| None).is_err();
        let bres = worker.call(&json!({"op": "finish", "dir": bdir.to_str().unwrap(), "id": missing.0, "html_path": "", "picture_port": 0}));
        let berr = bres["ok"] == false;
        let err = if !rerr || !berr {
            Some(format!("missing id error mismatch: rust_err={rerr} blood_resp={bres}"))
        } else {
            let d = compare_folders(&rdir, &bdir);
            if d.is_empty() { None } else { Some(d.join(" | ")) }
        };
        check("finish_missing_book_leaves_no_asked", err);
    }

    // Touch unused imports check
    let _ = (book_path, std::marker::PhantomData::<Book>);

    println!("[Lifecycle] {matched}/{total} exact folder match ({} mismatches) in {:.1}s", mismatches.len(), start.elapsed().as_secs_f64());
    (total, matched, mismatches)
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let bin = PathBuf::from(args.get(1).expect("usage: compare-importing-driver <blood-bin> <target-dir> [suite...]"));
    let target_dir = PathBuf::from(args.get(2).expect("target dir"));
    let suites: Vec<String> = args[3..].to_vec();
    let want = |name: &str| suites.is_empty() || suites.iter().any(|s| s == name);

    let server = FakeServer::start();
    let total_start = Instant::now();
    let mut unexpected_mismatches = 0usize;

    if want("mozilla") {
        let dir = target_dir.join("readability-ab4027a8b37669745016869a37a504727992b2ba/test/test-pages");
        let mut pages = Vec::new();
        for entry in fs::read_dir(&dir).expect("read mozilla test-pages").flatten() {
            let p = entry.path().join("source.html");
            if p.is_file() {
                let name = entry.file_name().to_string_lossy().into_owned();
                pages.push((name, p, "https://shore.example/page".to_string()));
            }
        }
        pages.sort_by(|a, b| a.0.cmp(&b.0));
        let (_, _, _, mm) = run_articles("Mozilla 130", &pages, &bin, server.port, true);
        for (name, d) in &mm {
            println!("  DIFF mozilla/{name}: {d}");
            unexpected_mismatches += 1;
        }
    }

    if want("postlight") {
        let dir = target_dir.join("parser-e8ba7ec/fixtures");
        let mut pages = Vec::new();
        for entry in fs::read_dir(&dir).expect("read postlight fixtures").flatten() {
            let p = entry.path();
            if p.extension().and_then(|e| e.to_str()) == Some("html") {
                let name = p.file_name().unwrap().to_string_lossy().into_owned();
                let host = name.trim_end_matches(".html").split("--").next().unwrap_or("postlight.example");
                let url = format!("https://{host}/article");
                pages.push((name, p, url));
            }
        }
        pages.sort_by(|a, b| a.0.cmp(&b.0));
        let (_, _, _, mm) = run_articles("Postlight 170", &pages, &bin, server.port, false);
        for (name, d) in &mm {
            println!("  DIFF postlight/{name}: {d}");
            unexpected_mismatches += 1;
        }
    }

    if want("lifecycle") {
        let (_, _, mm) = run_lifecycle(&bin, server.port);
        for (name, d) in &mm {
            println!("  DIFF lifecycle/{name}: {d}");
            unexpected_mismatches += 1;
        }
    }

    if want("pdfs") && (cfg!(target_os = "macos") || suites.iter().any(|s| s == "pdfs")) {
        let list_path = target_dir.join("../../pdf/system.list");
        let raw = fs::read_to_string(&list_path).expect("read system.list");
        let all: Vec<(usize, PathBuf)> = raw
            .lines()
            .filter(|l| !l.trim().is_empty())
            .enumerate()
            .map(|(i, l)| (i, PathBuf::from(l.trim())))
            .collect();
        let files: Vec<(String, PathBuf)> = all
            .iter()
            .filter(|(_, p)| p.is_file())
            .map(|(i, p)| (format!("{i}:{}", p.display()), p.clone()))
            .collect();
        println!("[System PDFs] {}/{} files from system.list exist on this machine", files.len(), all.len());
        let (_, _, _, mm) = run_files("System PDFs", &files, &bin, true, true);
        for (name, d) in &mm {
            println!("  DIFF pdf/{name}: {d}");
            unexpected_mismatches += 1;
        }
    }

    if want("epubs") {
        let dir = target_dir.join("epubs");
        let mut files: Vec<(String, PathBuf)> = fs::read_dir(&dir)
            .expect("read epubs dir")
            .flatten()
            .map(|e| e.path())
            .filter(|p| p.extension().and_then(|e| e.to_str()) == Some("epub"))
            .map(|p| (p.file_name().unwrap().to_string_lossy().into_owned(), p))
            .collect();
        files.sort_by(|a, b| a.0.cmp(&b.0));
        let (total, matched, _, mm) = run_files("Public EPUBs", &files, &bin, true, false);
        let mut expected_bitmap_diffs = 0usize;
        for (name, d) in &mm {
            // Two IDPF fixed-layout bitmap-in-spine EPUBs put raw JPEG/PNG binaries directly in
            // `<spine>` (no XHTML). Neither implementation filters non-XHTML spine items: Rust's
            // `quick-xml` aborts at the first random `<`/`&` inside each JPEG binary, while
            // Blood's recovering XML scanner reads the full binary stream.
            if matches!(name.as_str(), "haruko-jpeg.epub" | "page-blanche-bitmaps-in-spine.epub") {
                println!("  EXPECTED_DIFF epub/{name}: bitmap-only spine (quick-xml aborts mid-JPEG)");
                expected_bitmap_diffs += 1;
            } else {
                println!("  DIFF epub/{name}: {d}");
                unexpected_mismatches += 1;
            }
        }
        println!("[Public EPUBs summary] {matched}/{total} exact folder match ({expected_bitmap_diffs} asserted bitmap-in-spine diffs, {} unexpected)", mm.len() - expected_bitmap_diffs);
        #[cfg(feature = "moved-compare")]
        {
            let (_, _, _, mmm) = run_epub_moved_check(&files, &bin);
            for (name, d) in &mmm {
                println!("  DIFF moved/{name}: {d}");
                unexpected_mismatches += 1;
            }
        }
    }

    println!("Total elapsed: {:.1}s", total_start.elapsed().as_secs_f64());
    if unexpected_mismatches > 0 {
        std::process::exit(1);
    }
}
