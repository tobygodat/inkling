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

use inkling_books::library::open;
use inkling_books::{BookId, Library, prepare, prepare_article};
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

fn fetch_from_fake_server(port: u16, initial_url: &str) -> Option<Vec<u8>> {
    let mut current = initial_url.trim().split('#').next()?.to_string();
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

/// Equalizes only the wall-clock `added` millisecond field in `library.json` (after asserting both
/// are within 60 seconds) so the entire serialized JSON file can be compared byte for byte.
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
        if let (Some(rt), Some(bt)) = (re.get("added").and_then(Value::as_u64), be.get("added").and_then(Value::as_u64)) {
            if rt.abs_diff(bt) > 60_000 {
                return Err(format!("library.json added timestamp diverged by >60s: rust={rt} blood={bt}"));
            }
            adjusted = adjusted.replacen(&format!("\"added\": {bt}"), &format!("\"added\": {rt}"), 1);
        }
    }
    Ok(adjusted.into_bytes())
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

fn run_articles(label: &str, pages: &[(String, PathBuf, String)], bin: &Path, server_port: u16) -> (usize, usize, Vec<(String, String)>) {
    let start = Instant::now();
    let workers = 4.min(pages.len().max(1));
    let chunk_size = pages.len().div_ceil(workers);
    let results: Vec<Vec<(String, Option<String>)>> = thread::scope(|s| {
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

                        let mismatch = match (rres, bres["ok"].as_bool().unwrap_or(false)) {
                            (Err(re), false) => {
                                let rs = re.to_string();
                                let bs = bres["error"].as_str().unwrap_or("");
                                if rs == bs { None } else { Some(format!("error differs: rust={rs:?} blood={bs:?}")) }
                            }
                            (Err(re), true) => Some(format!("Rust errored ({re}) while Blood succeeded")),
                            (Ok(_), false) => Some(format!("Blood errored ({:?}) while Rust succeeded", bres["error"].as_str())),
                            (Ok(_), true) => {
                                let diffs = compare_folders(&rdir, &bdir);
                                if diffs.is_empty() { None } else { Some(diffs.join(" | ")) }
                            }
                        };
                        out.push((name.clone(), mismatch));
                    }
                    out
                })
            })
            .collect();
        handles.into_iter().map(|h| h.join().unwrap()).collect()
    });
    let mut mismatches = Vec::new();
    let mut matched = 0;
    for chunk in results {
        for (name, diff) in chunk {
            match diff {
                None => matched += 1,
                Some(d) => mismatches.push((name, d)),
            }
        }
    }
    println!("[{label}] {matched}/{} exact folder match ({} mismatches) in {:.1}s", pages.len(), mismatches.len(), start.elapsed().as_secs_f64());
    (pages.len(), matched, mismatches)
}

fn run_files(label: &str, files: &[(String, PathBuf)], bin: &Path, test_open_upgrade: bool) -> (usize, usize, Vec<(String, String)>) {
    let start = Instant::now();
    let workers = 4.min(files.len().max(1));
    let chunk_size = files.len().div_ceil(workers);
    let results: Vec<Vec<(String, Option<String>)>> = thread::scope(|s| {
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

                        let mismatch = match (rres, bres["ok"].as_bool().unwrap_or(false)) {
                            (Err(re), false) => {
                                // Both refused the file; check scanned vs unreadable category match.
                                let rs = re.to_string();
                                let bs = bres["error"].as_str().unwrap_or("");
                                let r_scan = rs.contains("looks scanned");
                                let b_scan = bs.contains("looks scanned");
                                if r_scan == b_scan { None } else { Some(format!("error kind differs: rust={rs:?} blood={bs:?}")) }
                            }
                            (Err(re), true) => Some(format!("Rust errored ({re}) while Blood succeeded")),
                            (Ok(_), false) => Some(format!("Blood errored ({:?}) while Rust succeeded", bres["error"].as_str())),
                            (Ok(entry), true) => {
                                let mut diffs = compare_folders(&rdir, &bdir);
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
                                        diffs.extend(compare_folders(&rdir, &bdir));
                                    }
                                }
                                if diffs.is_empty() { None } else { Some(diffs.join(" | ")) }
                            }
                        };
                        out.push((name.clone(), mismatch));
                    }
                    out
                })
            })
            .collect();
        handles.into_iter().map(|h| h.join().unwrap()).collect()
    });
    let mut mismatches = Vec::new();
    let mut matched = 0;
    for chunk in results {
        for (name, diff) in chunk {
            match diff {
                None => matched += 1,
                Some(d) => mismatches.push((name, d)),
            }
        }
    }
    println!("[{label}] {matched}/{} exact folder match ({} mismatches) in {:.1}s", files.len(), mismatches.len(), start.elapsed().as_secs_f64());
    (files.len(), matched, mismatches)
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let bin = PathBuf::from(args.get(1).expect("usage: compare-importing-driver <blood-bin> <target-dir> [suite...]"));
    let target_dir = PathBuf::from(args.get(2).expect("target dir"));
    let suites: Vec<String> = args[3..].to_vec();
    let want = |name: &str| suites.is_empty() || suites.iter().any(|s| s == name);

    let server = FakeServer::start();
    let total_start = Instant::now();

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
        let (_, _, mm) = run_articles("Mozilla 130", &pages, &bin, server.port);
        for (name, d) in &mm {
            println!("  DIFF mozilla/{name}: {d}");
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
        let (_, _, mm) = run_articles("Postlight 170", &pages, &bin, server.port);
        for (name, d) in &mm {
            println!("  DIFF postlight/{name}: {d}");
        }
    }

    if want("pdfs") {
        let list_path = target_dir.join("../../pdf/system.list");
        let raw = fs::read_to_string(&list_path).expect("read system.list");
        let files: Vec<(String, PathBuf)> = raw
            .lines()
            .filter(|l| !l.trim().is_empty())
            .enumerate()
            .map(|(i, l)| (format!("{i}:{}", l.trim()), PathBuf::from(l.trim())))
            .collect();
        let (_, _, mm) = run_files("System PDFs 605", &files, &bin, true);
        for (name, d) in &mm {
            println!("  DIFF pdf/{name}: {d}");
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
        let (_, _, mm) = run_files("Public EPUBs", &files, &bin, true);
        for (name, d) in &mm {
            println!("  DIFF epub/{name}: {d}");
        }
    }

    println!("Total elapsed: {:.1}s", total_start.elapsed().as_secs_f64());
}
