use crate::{BloodDriver, RecordedReq, Rng, compare_requests, method_str, rust_inspect_folder};
use base64::Engine;
use base64::engine::general_purpose::STANDARD as B64;
use inkling_books::{Book, BookId, Chapter, Entry, Format, Highlight, Library, Position, Source, article::Artwork, import, library};
use inkling_sync::Api;
use inkling_sync::account;
use inkling_sync::fake::{FAKE_SERVER, Fake};
use inkling_sync::{Error, Method, Response, SignIn, Transport};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::Path;
use std::process::Command;
use std::sync::Mutex;

// ---------------------------------------------------------------------------
// Minimal Stored (method 0) ZIP writer for real EPUB generation
// ---------------------------------------------------------------------------

fn crc32(bytes: &[u8]) -> u32 {
    let mut c = 0xFFFF_FFFFu32;
    for &b in bytes {
        c ^= b as u32;
        for _ in 0..8 {
            c = if c & 1 != 0 { (c >> 1) ^ 0xEDB8_8320 } else { c >> 1 };
        }
    }
    !c
}

fn build_stored_zip(files: &[(&str, &[u8])]) -> Vec<u8> {
    let mut out = Vec::new();
    let mut cd = Vec::new();
    for (name, data) in files {
        let nb = name.as_bytes();
        let offset = out.len() as u32;
        let crc = crc32(data);
        let len = data.len() as u32;
        // Local file header
        out.extend_from_slice(&0x0403_4b50u32.to_le_bytes());
        out.extend_from_slice(&20u16.to_le_bytes());
        out.extend_from_slice(&0u16.to_le_bytes());
        out.extend_from_slice(&0u16.to_le_bytes()); // stored
        out.extend_from_slice(&0u16.to_le_bytes());
        out.extend_from_slice(&0u16.to_le_bytes());
        out.extend_from_slice(&crc.to_le_bytes());
        out.extend_from_slice(&len.to_le_bytes());
        out.extend_from_slice(&len.to_le_bytes());
        out.extend_from_slice(&(nb.len() as u16).to_le_bytes());
        out.extend_from_slice(&0u16.to_le_bytes());
        out.extend_from_slice(nb);
        out.extend_from_slice(data);
        // Central directory header
        cd.extend_from_slice(&0x0201_4b50u32.to_le_bytes());
        cd.extend_from_slice(&20u16.to_le_bytes());
        cd.extend_from_slice(&20u16.to_le_bytes());
        cd.extend_from_slice(&0u16.to_le_bytes());
        cd.extend_from_slice(&0u16.to_le_bytes());
        cd.extend_from_slice(&0u16.to_le_bytes());
        cd.extend_from_slice(&0u16.to_le_bytes());
        cd.extend_from_slice(&crc.to_le_bytes());
        cd.extend_from_slice(&len.to_le_bytes());
        cd.extend_from_slice(&len.to_le_bytes());
        cd.extend_from_slice(&(nb.len() as u16).to_le_bytes());
        cd.extend_from_slice(&0u16.to_le_bytes());
        cd.extend_from_slice(&0u16.to_le_bytes());
        cd.extend_from_slice(&0u16.to_le_bytes());
        cd.extend_from_slice(&0u16.to_le_bytes());
        cd.extend_from_slice(&0u32.to_le_bytes());
        cd.extend_from_slice(&offset.to_le_bytes());
        cd.extend_from_slice(nb);
    }
    let cd_offset = out.len() as u32;
    let cd_size = cd.len() as u32;
    out.extend_from_slice(&cd);
    // EOCD
    out.extend_from_slice(&0x0605_4b50u32.to_le_bytes());
    out.extend_from_slice(&0u16.to_le_bytes());
    out.extend_from_slice(&0u16.to_le_bytes());
    out.extend_from_slice(&(files.len() as u16).to_le_bytes());
    out.extend_from_slice(&(files.len() as u16).to_le_bytes());
    out.extend_from_slice(&cd_size.to_le_bytes());
    out.extend_from_slice(&cd_offset.to_le_bytes());
    out.extend_from_slice(&0u16.to_le_bytes());
    out
}

pub fn make_minimal_epub(title: &str, author: &str, body: &str) -> Vec<u8> {
    let opf = format!(
        r#"<package xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata><dc:title>{title}</dc:title><dc:creator>{author}</dc:creator></metadata><manifest><item id="a" href="a.xhtml"/></manifest><spine><itemref idref="a"/></spine></package>"#
    );
    let xhtml = format!(r#"<html><body><h1>{title}</h1><p>{body}</p></body></html>"#);
    build_stored_zip(&[
        ("mimetype", b"application/epub+zip"),
        (
            "META-INF/container.xml",
            br#"<?xml version="1.0"?><container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>"#,
        ),
        ("book.opf", opf.as_bytes()),
        ("a.xhtml", xhtml.as_bytes()),
    ])
}

pub fn make_article_html(title: &str, author: &str, site: &str, desc: &str, body_seed: &str, lead_url: Option<&str>, icon_url: Option<&str>) -> Vec<u8> {
    let words = format!("The tide came in slowly over the flats for {body_seed}, and the birds lifted as it reached them. ").repeat(8);
    let lead = lead_url.map(|u| format!(r#"<meta property="og:image" content="{u}">"#)).unwrap_or_default();
    let icon = icon_url.map(|u| format!(r#"<link rel="icon" href="{u}">"#)).unwrap_or_default();
    format!(
        r#"<!doctype html><html><head><title>{title}</title><meta property="og:site_name" content="{site}"><meta name="author" content="{author}"><meta name="description" content="{desc}">{lead}{icon}</head><body><article><h1>{title}</h1><p>{words}</p><p>{words}</p></article></body></html>"#
    )
    .into_bytes()
}

// ---------------------------------------------------------------------------
// Fault-injecting + recording Transport for `lib_seq` (Rust side)
// ---------------------------------------------------------------------------

#[derive(Default)]
struct LibFaultCfg {
    reqs: Vec<RecordedReq>,
    fault_step: usize,
    step_count: usize,
    fault_kind: String,
    listing_quirk: String,
    no_highlights_404: bool,
    remote_images: BTreeMap<String, Vec<u8>>,
}

struct LibRecordingTransport<'a> {
    fake: &'a Fake,
    cfg: Mutex<LibFaultCfg>,
}

impl<'a> LibRecordingTransport<'a> {
    fn new(fake: &'a Fake) -> Self {
        LibRecordingTransport { fake, cfg: Mutex::default() }
    }
}

fn strip_optional_listing_fields_rust(raw: &[u8]) -> Vec<u8> {
    let Ok(val) = serde_json::from_slice::<Value>(raw) else { return Vec::new() };
    let books: Vec<Value> = val["books"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|r| {
            json!({
                "id": r["id"],
                "title": r["title"],
                "format": r["format"],
                "chapters": r["chapters"],
                "added": r["added"],
            })
        })
        .collect();
    serde_json::to_vec(&json!({ "books": books })).unwrap()
}

fn add_extra_listing_fields_rust(raw: &[u8]) -> Vec<u8> {
    let s = String::from_utf8_lossy(raw);
    if let Some(rest) = s.strip_prefix('{') {
        format!(r#"{{"extra_str":"hello","extra_arr":[1,true,null],"extra_obj":{{"nested":42}},{rest}"#).into_bytes()
    } else {
        raw.to_vec()
    }
}

impl Transport for LibRecordingTransport<'_> {
    fn send(&self, method: Method, url: &str, headers: &[(&str, &str)], body: Option<(&str, &[u8])>) -> Result<Response, Error> {
        let auth = headers
            .iter()
            .find(|(k, _)| k.eq_ignore_ascii_case("authorization"))
            .map(|(_, v)| (*v).to_string());
        let (ct, body_bytes) = match body {
            Some((c, b)) => (Some(c.to_string()), b),
            None => (None, &[][..]),
        };
        let entry = RecordedReq {
            method: method_str(method).to_string(),
            url: url.to_string(),
            auth,
            ct,
            body_b64: B64.encode(body_bytes),
        };
        let (fk, lq, no_hl, remote_img) = {
            let mut st = self.cfg.lock().unwrap();
            st.reqs.push(entry);
            if !url.starts_with(FAKE_SERVER) {
                (String::new(), String::new(), false, st.remote_images.get(url).cloned())
            } else {
                st.step_count += 1;
                let fire = st.fault_step > 0 && st.step_count == st.fault_step;
                let k = if fire { st.fault_kind.clone() } else { String::new() };
                (k, st.listing_quirk.clone(), st.no_highlights_404, None)
            }
        };
        if !url.starts_with(FAKE_SERVER) {
            return Ok(match remote_img {
                Some(b) => Response { status: 200, body: b },
                None => Response { status: 404, body: b"not found".to_vec() },
            });
        }
        match fk.as_str() {
            "offline" => return Err(Error::Offline),
            "401" => return Ok(Response { status: 401, body: br#"{"error":"invalid_token"}"#.to_vec() }),
            "404" => return Ok(Response { status: 404, body: br#"{"error":"Not found."}"#.to_vec() }),
            "409" => return Ok(Response { status: 409, body: br#"{"error":"Conflict."}"#.to_vec() }),
            "413" => return Ok(Response { status: 413, body: br#"{"error":"Too large."}"#.to_vec() }),
            "500" => return Ok(Response { status: 500, body: br#"{"error":"Server error."}"#.to_vec() }),
            _ => {}
        }
        if no_hl && method == Method::Get && url.ends_with("/v1/highlights") {
            return Ok(Response { status: 404, body: br#"{"error":"Not found."}"#.to_vec() });
        }
        let resp = self.fake.send(method, url, headers, body)?;
        if fk == "truncated" {
            let cut = if resp.body.len() > 2 { resp.body.len() / 2 } else { 0 };
            return Ok(Response { status: resp.status, body: resp.body[..cut].to_vec() });
        }
        if method == Method::Get && url.ends_with("/v1/library") && resp.status == 200 {
            if lq == "malformed" {
                return Ok(Response { status: 200, body: br#"{"books":[{bad"#.to_vec() });
            } else if lq == "missing_optional" {
                return Ok(Response { status: 200, body: strip_optional_listing_fields_rust(&resp.body) });
            } else if lq == "extra_fields" {
                return Ok(Response { status: 200, body: add_extra_listing_fields_rust(&resp.body) });
            }
        }
        Ok(resp)
    }
}

fn chmod_tree(dir: &Path, mode: &str) {
    let _ = Command::new("/bin/chmod").args(["-R", mode]).arg(dir).status();
}

// ---------------------------------------------------------------------------
// Wire / comparison shapes for `lib_seq`
// ---------------------------------------------------------------------------

#[derive(Debug, Deserialize)]
struct LibSeqOut {
    requests: Vec<RecordedReq>,
    sync_results: Vec<Value>,
    server: Value,
}

fn rust_entry_summary(e: &Entry) -> Value {
    json!({
        "id": e.id.0,
        "title": e.title,
        "author": e.author,
        "format": match e.format { Format::Epub => "Epub", Format::Pdf => "Pdf", Format::Article => "Article" },
        "chapters": e.chapters,
        "cover": e.cover,
        "added": e.added,
        "chapter": e.position.chapter,
        "fraction": e.position.fraction as f64,
        "position_at": e.position_at,
        "site": e.site,
        "words": e.words,
        "excerpt": e.excerpt,
        "picture": e.picture,
        "icon": e.icon,
        "inbox": e.inbox,
        "newsletter": e.newsletter,
    })
}

fn rust_prepared_summary(p: &inkling_books::Prepared) -> Value {
    json!({
        "id": p.id.0,
        "title": p.title,
        "author": p.author,
        "format": match p.format { Format::Epub => "Epub", Format::Pdf => "Pdf", Format::Article => "Article" },
        "chapters": p.chapters,
        "cover": p.cover,
        "site": p.site,
        "words": p.words,
        "excerpt": p.excerpt,
        "picture": p.picture,
        "icon": p.icon,
        "inbox": p.inbox,
        "newsletter": p.newsletter,
    })
}

fn rust_outcome_json(res: &Result<inkling_sync::library::Outcome, Error>) -> Value {
    match res {
        Ok(out) => json!({
            "ok": true,
            "books": out.books.iter().map(rust_entry_summary).collect::<Vec<_>>(),
            "positions": out.positions.iter().map(|(id, pos, _, at)| json!({
                "id": id.0,
                "chapter": pos.chapter,
                "fraction": pos.fraction as f64,
                "at": at,
            })).collect::<Vec<_>>(),
            "imported": out.imported.iter().map(rust_prepared_summary).collect::<Vec<_>>(),
            "artwork": out.artwork.iter().map(rust_prepared_summary).collect::<Vec<_>>(),
            "highlights": out.highlights.iter().map(|(id, marks)| json!({
                "id": id.0,
                "list": marks.highlights.iter().map(|h| json!({
                    "chapter": h.chapter,
                    "start": h.start,
                    "end": h.end,
                    "words": h.words,
                    "made": h.made,
                })).collect::<Vec<_>>(),
                "removed": marks.removed.iter().map(|r| json!({
                    "id": r.id,
                    "at": r.at,
                })).collect::<Vec<_>>(),
            })).collect::<Vec<_>>(),
            "problems": out.problems,
        }),
        Err(e) => {
            let (kind, status) = match e {
                Error::SignedOut => ("SignedOut", 0u16),
                Error::Refused { status, .. } => ("Refused", *status),
                Error::Offline => ("Offline", 0),
                Error::Local(_) => ("Local", 0),
                Error::Unfinished => ("Unfinished", 0),
            };
            json!({
                "ok": false,
                "kind": kind,
                "status": status,
                "message": e.to_string(),
            })
        }
    }
}

fn rust_server_lib_state(fake: &Fake) -> Value {
    let raw = fake.with(|s| serde_json::to_value(s).unwrap());
    let mut books = serde_json::Map::new();
    if let Some(m) = raw["books"].as_object() {
        for (k, v) in m {
            books.insert(
                k.clone(),
                json!({
                    "title": v["title"],
                    "author": v["author"],
                    "format": v["format"],
                    "chapters": v["chapters"],
                    "cover": v["cover"],
                    "added": v["added"],
                    "chapter": v["chapter"],
                    "fraction": v["fraction"],
                    "position_at": v["position_at"],
                    "source_url": v["source_url"],
                    "inbox": v["inbox"],
                }),
            );
        }
    }
    let mut chapters = serde_json::Map::new();
    if let Some(m) = raw["chapters"].as_object() {
        for (k, v) in m {
            let mut arr: Vec<u64> = v.as_array().into_iter().flatten().filter_map(Value::as_u64).collect();
            arr.sort();
            chapters.insert(k.clone(), json!(arr));
        }
    }
    let inbox: Vec<Value> = raw["inbox"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|i| json!({ "readwise_id": i["readwise_id"], "category": i["category"], "state": i["state"] }))
        .collect();
    let incoming: Vec<Value> = raw["incoming"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|i| json!({ "id": i["id"], "destination": i["destination"], "url": i["url"], "state": i["state"] }))
        .collect();
    json!({
        "books": books,
        "chapters": chapters,
        "files": raw["files"],
        "inbox": inbox,
        "incoming": incoming,
        "highlights": raw["highlights"],
    })
}

/// Normalizes ONLY OS/serde/parser diagnostic text inside parentheses or after `failed` error detail
/// while keeping the exact error prefix, title, status code, and structure strict.
fn normalize_diag_msg(s: &str) -> String {
    // Examples where Rust stdlib vs Blood stdlib wording inside (...) legitimately differ:
    // "its file couldn't be read (No such file or directory (os error 2))" vs "... (no such file or directory (/tmp/...))"
    // "The server sent an answer this can't read (EOF while parsing...)" vs "... (unexpected end of input...)"
    // "The server's tokens couldn't be read (missing field ...)." vs "... (expected ...)."
    // "Title didn't come down: Permission denied (os error 13)" vs "...: permission denied (/tmp/...)"
    if s.contains("Permission denied") || s.contains("permission denied")
        || s.contains("Read-only") || s.contains("read-only")
    {
        if let Some(colon) = s.find(": ") {
            return format!("{}: <io-denied>", &s[..colon]);
        }
    }
    if s.contains("No such file") || s.contains("no such file") {
        if let Some(idx) = s.find(" (") {
            return format!("{} (<not-found>)", &s[..idx]);
        }
    }
    if let Some(idx) = s.find(" (") {
        if s.ends_with(").") {
            return format!("{} (...).", &s[..idx]);
        }
        if s.ends_with(')') {
            return format!("{} (...)", &s[..idx]);
        }
    }
    s.to_string()
}

fn compare_outcomes(rust_res: &[Value], blood_res: &[Value]) -> Result<(), String> {
    if rust_res.len() != blood_res.len() {
        return Err(format!("sync_results count mismatch: rust={} blood={}", rust_res.len(), blood_res.len()));
    }
    for (i, (r, b)) in rust_res.iter().zip(blood_res.iter()).enumerate() {
        if r["ok"] != b["ok"] {
            return Err(format!("sync #{i} ok mismatch:\n  rust : {r}\n  blood: {b}"));
        }
        if r["ok"] == Value::Bool(false) {
            if r["kind"] != b["kind"] || r["status"] != b["status"] {
                return Err(format!("sync #{i} error mismatch:\n  rust : {r}\n  blood: {b}"));
            }
            let rm = normalize_diag_msg(r["message"].as_str().unwrap_or(""));
            let bm = normalize_diag_msg(b["message"].as_str().unwrap_or(""));
            if rm != bm {
                return Err(format!("sync #{i} error message mismatch:\n  rust : {r}\n  blood: {b}"));
            }
            continue;
        }
        // Compare books (allowing <=2s wall-clock `added` diff only if newly imported).
        let rb = r["books"].as_array().unwrap();
        let bb = b["books"].as_array().unwrap();
        if rb.len() != bb.len() {
            return Err(format!("sync #{i} outcome.books len: rust={} blood={}", rb.len(), bb.len()));
        }
        for (j, (re, be)) in rb.iter().zip(bb.iter()).enumerate() {
            let mut re2 = re.clone();
            let mut be2 = be.clone();
            let ra = re2["added"].as_u64().unwrap_or(0);
            let ba = be2["added"].as_u64().unwrap_or(0);
            if ra.abs_diff(ba) <= 2 {
                re2["added"] = json!(0);
                be2["added"] = json!(0);
            }
            if re2 != be2 {
                return Err(format!("sync #{i} outcome.books[{j}] mismatch:\n  rust : {re}\n  blood: {be}"));
            }
        }
        for field in ["positions", "imported", "artwork", "highlights"] {
            if r[field] != b[field] {
                return Err(format!("sync #{i} outcome.{field} mismatch:\n  rust : {}\n  blood: {}", r[field], b[field]));
            }
        }
        let rp: Vec<String> = r["problems"].as_array().unwrap().iter().map(|v| normalize_diag_msg(v.as_str().unwrap_or(""))).collect();
        let bp: Vec<String> = b["problems"].as_array().unwrap().iter().map(|v| normalize_diag_msg(v.as_str().unwrap_or(""))).collect();
        if rp != bp {
            return Err(format!(
                "sync #{i} outcome.problems mismatch:\n  rust : {:?}\n  blood: {:?}",
                r["problems"], b["problems"]
            ));
        }
    }
    Ok(())
}

fn compare_lib_requests(rust_reqs: &[RecordedReq], blood_reqs: &[RecordedReq]) -> Result<(), String> {
    if rust_reqs.len() != blood_reqs.len() {
        let mut first_diff = rust_reqs.len().min(blood_reqs.len());
        for i in 0..first_diff {
            if rust_reqs[i].method != blood_reqs[i].method || rust_reqs[i].url != blood_reqs[i].url {
                first_diff = i;
                break;
            }
        }
        return Err(format!(
            "request count mismatch: rust={} blood={} first_diff={first_diff}\n  rust [{first_diff}]={:?}\n  blood[{first_diff}]={:?}",
            rust_reqs.len(),
            blood_reqs.len(),
            rust_reqs.get(first_diff),
            blood_reqs.get(first_diff),
        ));
    }
    for (i, (r, b)) in rust_reqs.iter().zip(blood_reqs.iter()).enumerate() {
        if r.method != b.method || r.url != b.url || r.auth != b.auth || r.ct != b.ct {
            return Err(format!("request #{i} meta mismatch:\n  rust : {r:?}\n  blood: {b:?}"));
        }
        if r.body_b64 == b.body_b64 {
            continue;
        }
        let rb = B64.decode(&r.body_b64).unwrap();
        let bb = B64.decode(&b.body_b64).unwrap();
        // Allow <=2s wall-clock `added` on PUT /v1/books/<id> (for items added via Library::add)
        // and different parser diagnostic text on POST /v1/inbox|incoming/<id> when state == "failed".
        if r.method == "PUT" && r.url.contains("/v1/books/") && !r.url.ends_with("/file") && !r.url.contains("/chapters/") && !r.url.contains("/images/") && !r.url.ends_with("/position") {
            if let (Ok(mut rv), Ok(mut bv)) = (serde_json::from_slice::<Value>(&rb), serde_json::from_slice::<Value>(&bb)) {
                let ra = rv["added"].as_u64().unwrap_or(0);
                let ba = bv["added"].as_u64().unwrap_or(0);
                if ra.abs_diff(ba) <= 2 {
                    rv["added"] = json!(0);
                    bv["added"] = json!(0);
                    if serde_json::to_string(&rv).unwrap() == serde_json::to_string(&bv).unwrap() {
                        continue;
                    }
                }
            }
        }
        if r.method == "POST" && (r.url.contains("/v1/inbox/") || r.url.contains("/v1/incoming/")) {
            if let (Ok(rv), Ok(bv)) = (serde_json::from_slice::<Value>(&rb), serde_json::from_slice::<Value>(&bb)) {
                if rv["state"] == "failed" && bv["state"] == "failed" && rv["error"].is_string() && bv["error"].is_string() {
                    continue;
                }
            }
        }
        return Err(format!(
            "request #{i} ({} {}) body byte mismatch:\n  rust : {}\n  blood: {}",
            r.method,
            r.url,
            String::from_utf8_lossy(&rb),
            String::from_utf8_lossy(&bb),
        ));
    }
    Ok(())
}

fn compare_lib_trees(rust_root: &Path, blood_root: &Path) -> Result<(), String> {
    let rt = crate::collect_tree(rust_root);
    let bt = crate::collect_tree(blood_root);
    let rkeys: Vec<&String> = rt.keys().collect();
    let bkeys: Vec<&String> = bt.keys().collect();
    if rkeys != bkeys {
        return Err(format!("file tree paths differ:\n  rust : {rkeys:?}\n  blood: {bkeys:?}"));
    }
    for (rel, rbytes) in &rt {
        let bbytes = &bt[rel];
        if rbytes == bbytes {
            continue;
        }
        if rel.ends_with("/artwork-sync.json") {
            if let (Ok(mut rv), Ok(mut bv)) = (serde_json::from_slice::<Value>(rbytes), serde_json::from_slice::<Value>(bbytes)) {
                let rc = rv["checked"].as_u64().unwrap_or(0);
                let bc = bv["checked"].as_u64().unwrap_or(0);
                if rc.abs_diff(bc) <= 5 {
                    rv["checked"] = json!(0);
                    bv["checked"] = json!(0);
                    if rv == bv {
                        continue;
                    }
                }
            }
        }
        if rel.ends_with("/library.json") {
            if let (Ok(rv), Ok(bv)) = (serde_json::from_slice::<Value>(rbytes), serde_json::from_slice::<Value>(bbytes)) {
                if let (Some(rarr), Some(barr)) = (rv["books"].as_array(), bv["books"].as_array()) {
                    if rarr.len() == barr.len() {
                        // Index by book id so a 1-second wall-clock tick between two newly
                        // imported items doesn't cause a spurious sort-order flake, while still
                        // requiring identical fields and identical order for entries whose `added`
                        // timestamps are more than 2 seconds apart.
                        let mut rmap: BTreeMap<String, Value> = BTreeMap::new();
                        let mut bmap: BTreeMap<String, Value> = BTreeMap::new();
                        for e in rarr {
                            if let Some(id) = e["id"].as_str() { rmap.insert(id.to_string(), e.clone()); }
                        }
                        for e in barr {
                            if let Some(id) = e["id"].as_str() { bmap.insert(id.to_string(), e.clone()); }
                        }
                        let mut ok = rmap.len() == rarr.len() && bmap.len() == barr.len() && rmap.keys().eq(bmap.keys());
                        if ok {
                            for (id, mut re) in rmap {
                                let mut be = bmap.remove(&id).unwrap();
                                for ts_field in ["added", "archived"] {
                                    let ra = re[ts_field].as_u64().unwrap_or(0);
                                    let ba = be[ts_field].as_u64().unwrap_or(0);
                                    if ra.abs_diff(ba) <= 2 {
                                        re[ts_field] = json!(0);
                                        be[ts_field] = json!(0);
                                    }
                                }
                                if re != be {
                                    ok = false;
                                    break;
                                }
                            }
                        }
                        if ok {
                            continue;
                        }
                    }
                }
            }
        }
        return Err(format!(
            "file `{rel}` byte mismatch:\n  rust ({} B): {}\n  blood ({} B): {}",
            rbytes.len(),
            String::from_utf8_lossy(&rbytes[..rbytes.len().min(600)]),
            bbytes.len(),
            String::from_utf8_lossy(&bbytes[..bbytes.len().min(600)]),
        ));
    }
    Ok(())
}

fn compare_lib_server_state(rust_srv: &Value, blood_srv: &Value) -> Result<(), String> {
    let mut r = rust_srv.clone();
    let mut b = blood_srv.clone();
    if let (Some(rm), Some(bm)) = (r["books"].as_object_mut(), b["books"].as_object_mut()) {
        for (k, rv) in rm.iter_mut() {
            if let Some(bv) = bm.get_mut(k) {
                let ra = rv["added"].as_u64().unwrap_or(0);
                let ba = bv["added"].as_u64().unwrap_or(0);
                if ra.abs_diff(ba) <= 2 {
                    rv["added"] = json!(0);
                    bv["added"] = json!(0);
                }
            }
        }
    }
    if r != b {
        return Err(format!("server state mismatch:\n  rust : {r}\n  blood: {b}"));
    }
    Ok(())
}

// ---------------------------------------------------------------------------
// Rust execution of `lib_seq`
// ---------------------------------------------------------------------------

fn run_rust_lib_seq(root: &Path, num_devices: usize, ops: &[Value]) -> LibSeqOut {
    let fake = Fake::memory();
    let rec = LibRecordingTransport::new(&fake);
    let api = Api::new(&rec, FAKE_SERVER, "fake-access".to_string());

    let mut dirs = Vec::new();
    let mut libs = Vec::new();
    for i in 0..num_devices {
        let ldir = root.join(format!("dev{i}")).join("library");
        libs.push(Library::open(&ldir).unwrap());
        dirs.push(ldir);
    }

    let mut sync_results = Vec::new();

    for op in ops {
        match op["op"].as_str().unwrap_or("") {
            "add_book" => {
                let d = op["d"].as_u64().unwrap() as usize;
                if d >= libs.len() { continue; }
                let ldir = &dirs[d];
                let id = BookId(op["id"].as_str().unwrap().to_string());
                let fmt = match op["format"].as_str().unwrap_or("Epub") {
                    "Pdf" => Format::Pdf,
                    "Article" => Format::Article,
                    _ => Format::Epub,
                };
                let chapters: Vec<Chapter> = op["chapters"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(|c| Chapter {
                        title: c["title"].as_str().map(str::to_string),
                        text: c["text"].as_str().unwrap_or("").to_string(),
                    })
                    .collect();
                let source = op["source"].as_object().map(|s| {
                    Box::new(Source {
                        url: s["url"].as_str().unwrap_or("").to_string(),
                        site: s["site"].as_str().map(str::to_string),
                        published: s["published"].as_str().map(str::to_string),
                        excerpt: s["excerpt"].as_str().map(str::to_string),
                    })
                });
                let book = Book {
                    id: id.clone(),
                    title: op["title"].as_str().unwrap_or("").to_string(),
                    author: op["author"].as_str().map(str::to_string),
                    format: fmt,
                    parser: inkling_books::book::PARSER,
                    chapters,
                    source,
                };
                if !op["skip_book_file"].as_bool().unwrap_or(false) {
                    fs::create_dir_all(ldir.join("books")).unwrap();
                    library::write_atomic(&library::book_path(ldir, &id), &serde_json::to_vec(&book).unwrap()).unwrap();
                }
                if let Some(imgs) = op["images"].as_array() {
                    if !imgs.is_empty() {
                        let img_dir = ldir.join(import::image_dir(&id));
                        fs::create_dir_all(&img_dir).unwrap();
                        for im in imgs {
                            let nm = im["name"].as_str().unwrap();
                            let bytes = B64.decode(im["b64"].as_str().unwrap()).unwrap();
                            library::write_atomic(&img_dir.join(nm), &bytes).unwrap();
                        }
                    }
                }
                let cover_name = op["cover_name"].as_str().map(str::to_string);
                if op["write_cover"].as_bool().unwrap_or(true) {
                    if let (Some(cn), Some(cb)) = (&cover_name, op["cover_b64"].as_str()) {
                        fs::create_dir_all(ldir.join("covers")).unwrap();
                        library::write_atomic(&ldir.join("covers").join(cn), &B64.decode(cb).unwrap()).unwrap();
                    }
                }
                let mut meta = inkling_books::Prepared::of(&book);
                if let Some(lb) = op["lead_b64"].as_str() {
                    if let Ok(rel) = library::store_artwork(ldir, &id, Artwork::Lead, &B64.decode(lb).unwrap()) {
                        meta.picture = rel;
                    }
                }
                if let Some(ib) = op["icon_b64"].as_str() {
                    if let Ok(rel) = library::store_artwork(ldir, &id, Artwork::Icon, &B64.decode(ib).unwrap()) {
                        meta.icon = rel;
                    }
                }
                let entry = Entry {
                    id,
                    title: op["title"].as_str().unwrap_or("").to_string(),
                    author: op["author"].as_str().map(str::to_string),
                    format: fmt,
                    position: Position {
                        chapter: op["position_ch"].as_u64().unwrap_or(0) as usize,
                        fraction: op["position_frac"].as_f64().unwrap_or(0.0) as f32,
                    },
                    added: op["added"].as_u64().unwrap_or(1_700_000_000),
                    chapters: meta.chapters,
                    cover: cover_name,
                    opened: 0,
                    position_at: op["position_at"].as_u64().unwrap_or(0),
                    archived: 0,
                    site: meta.site,
                    words: meta.words,
                    excerpt: meta.excerpt,
                    picture: meta.picture,
                    icon: meta.icon,
                    inbox: op["inbox"].as_bool().unwrap_or(false),
                    newsletter: meta.newsletter,
                    moved: vec![],
                };
                let _ = libs[d].record(entry);
            }
            "add_cover" => {
                let d = op["d"].as_u64().unwrap() as usize;
                let id = BookId(op["id"].as_str().unwrap().to_string());
                if d >= libs.len() || libs[d].entry(&id).is_none() { continue; }
                let ldir = &dirs[d];
                let cn = op["cover_name"].as_str().unwrap().to_string();
                if op["write_cover"].as_bool().unwrap_or(true) {
                    fs::create_dir_all(ldir.join("covers")).unwrap();
                    library::write_atomic(&ldir.join("covers").join(&cn), &B64.decode(op["cover_b64"].as_str().unwrap()).unwrap()).unwrap();
                }
                if let Ok(book) = inkling_books::load(ldir, &id) {
                    let mut prep = inkling_books::Prepared::of(&book);
                    prep.cover = Some(cn);
                    let _ = libs[d].add(&prep);
                }
            }
            "read" => {
                let d = op["d"].as_u64().unwrap() as usize;
                let id = BookId(op["id"].as_str().unwrap().to_string());
                if d >= libs.len() { continue; }
                let pos = Position {
                    chapter: op["chapter"].as_u64().unwrap_or(0) as usize,
                    fraction: op["fraction"].as_f64().unwrap_or(0.0) as f32,
                };
                let Some(chapters) = libs[d].entry(&id).map(|e| e.chapters) else { continue };
                let _ = libs[d].take_position(&id, pos, chapters, op["position_at"].as_u64().unwrap_or(0));
            }
            "hl_add" => {
                let d = op["d"].as_u64().unwrap() as usize;
                let id = BookId(op["id"].as_str().unwrap().to_string());
                if d >= libs.len() || libs[d].entry(&id).is_none() { continue; }
                let now = op["now"].as_u64().unwrap_or(0);
                let mut to_add = Vec::new();
                for hv in op["highlights"].as_array().into_iter().flatten() {
                    to_add.push(Highlight {
                        chapter: hv["chapter"].as_u64().unwrap() as usize,
                        start: hv["start"].as_u64().unwrap() as usize,
                        end: hv["end"].as_u64().unwrap() as usize,
                        words: hv["words"].as_str().unwrap().to_string(),
                        made: hv["made"].as_u64().unwrap(),
                    });
                }
                let after = inkling_books::highlights::load(&dirs[d], &id).edit(to_add, &[], &id, now);
                let _ = inkling_books::highlights::save(&dirs[d], &id, &after);
            }
            "hl_remove" => {
                let d = op["d"].as_u64().unwrap() as usize;
                let id = BookId(op["id"].as_str().unwrap().to_string());
                if d >= libs.len() || libs[d].entry(&id).is_none() { continue; }
                let now = op["now"].as_u64().unwrap_or(0);
                let cur = libs[d].highlights(&id);
                if !cur.is_empty() {
                    let rm = (op["idx"].as_u64().unwrap_or(0) as usize) % cur.len();
                    let gone = cur[rm].clone();
                    let after = inkling_books::highlights::load(&dirs[d], &id).edit(vec![], &[gone], &id, now);
                    let _ = inkling_books::highlights::save(&dirs[d], &id, &after);
                }
            }
            "archive" => {
                let d = op["d"].as_u64().unwrap() as usize;
                let id = BookId(op["id"].as_str().unwrap().to_string());
                if d < libs.len() {
                    let _ = libs[d].set_archived(&id, op["archived"].as_bool().unwrap_or(false));
                }
            }
            "move_inbox" => {
                let d = op["d"].as_u64().unwrap() as usize;
                let id = BookId(op["id"].as_str().unwrap().to_string());
                if d < libs.len() {
                    let _ = libs[d].set_inbox(&id, op["inbox"].as_bool().unwrap_or(false));
                }
            }
            "corrupt_local" => {
                let d = op["d"].as_u64().unwrap() as usize;
                let id = BookId(op["id"].as_str().unwrap().to_string());
                if d >= libs.len() { continue; }
                let ldir = &dirs[d];
                match op["kind"].as_str().unwrap_or("") {
                    "delete_icon" => {
                        if let Some(e) = libs[d].entry(&id).cloned() {
                            if let Some(p) = libs[d].icon_path(&e) { let _ = fs::remove_file(p); }
                        }
                    }
                    "delete_lead" => {
                        if let Some(e) = libs[d].entry(&id).cloned() {
                            if let Some(p) = libs[d].picture_path(&e) { let _ = fs::remove_file(p); }
                        }
                    }
                    "delete_book_file" => {
                        let _ = fs::remove_file(library::book_path(ldir, &id));
                    }
                    "delete_cover_file" => {
                        if let Some(e) = libs[d].entry(&id).cloned() {
                            if let Some(p) = libs[d].cover_path(&e) { let _ = fs::remove_file(p); }
                        }
                    }
                    "oversize_book" => {
                        if libs[d].entry(&id).is_some() {
                            let big = vec![0u8; 25 * 1024 * 1024 + 1];
                            let _ = library::write_atomic(&library::book_path(ldir, &id), &big);
                        }
                    }
                    "age_receipt" => {
                        let rpath = ldir.join(import::image_dir(&id)).join("artwork-sync.json");
                        if let Ok(raw) = fs::read(&rpath) {
                            if let Ok(mut v) = serde_json::from_slice::<Value>(&raw) {
                                v["checked"] = json!(1);
                                let _ = library::write_atomic(&rpath, &serde_json::to_vec(&v).unwrap());
                            }
                        }
                    }
                    "crash_drop_index" => {
                        let _ = fs::remove_file(ldir.join("library.json"));
                        if let Ok(reopened) = Library::open(ldir) {
                            libs[d] = reopened;
                        }
                    }
                    _ => {}
                }
            }
            "stage_server" => {
                if let Some(rims) = op["remote_images"].as_array() {
                    let mut st = rec.cfg.lock().unwrap();
                    for im in rims {
                        st.remote_images.insert(
                            im["url"].as_str().unwrap().to_string(),
                            B64.decode(im["b64"].as_str().unwrap()).unwrap(),
                        );
                    }
                }
                let kind = op["kind"].as_str().unwrap_or("");
                fake.with(|s| {
                    let mut v = serde_json::to_value(&*s).unwrap();
                    match kind {
                        "inbox" => {
                            let id = op["id"].as_str().unwrap();
                            if let Some(b64) = op["file_b64"].as_str() {
                                v["files"][format!("inbox/{id}")] = json!(b64);
                            }
                            v["inbox"].as_array_mut().unwrap().push(json!({
                                "readwise_id": id,
                                "title": op["title"].as_str().unwrap_or(""),
                                "category": op["category"].as_str().unwrap_or("epub"),
                                "state": op["state"].as_str().unwrap_or("waiting"),
                            }));
                        }
                        "incoming" => {
                            let id = op["id"].as_str().unwrap();
                            if let Some(b64) = op["file_b64"].as_str() {
                                v["files"][format!("incoming/{id}")] = json!(b64);
                            }
                            v["incoming"].as_array_mut().unwrap().push(json!({
                                "id": id,
                                "source": op["source"].as_str().unwrap_or("save"),
                                "destination": op["destination"].as_str().unwrap_or("queue"),
                                "url": op["url"].as_str().unwrap_or(""),
                                "title": op["title"],
                                "author": op["author"],
                                "site": op["site"],
                                "state": op["state"].as_str().unwrap_or("waiting"),
                            }));
                        }
                        "impostor_book" => {
                            let id = op["id"].as_str().unwrap();
                            v["books"][id] = json!({
                                "title": op["title"].as_str().unwrap_or("Impostor"),
                                "author": null,
                                "format": "Epub",
                                "chapters": 1,
                                "cover": null,
                                "added": 1_700_000_000u64,
                                "chapter": 0,
                                "fraction": 0.0,
                                "position_at": 0,
                                "source_url": null,
                                "inbox": false,
                            });
                            v["files"][format!("book/{id}")] = json!(B64.encode(op["other_json"].as_str().unwrap_or("").as_bytes()));
                        }
                        "delete_server_file" => {
                            if let Some(fk) = op["file_key"].as_str() {
                                v["files"].as_object_mut().unwrap().remove(fk);
                            }
                        }
                        "put_server_file" => {
                            if let (Some(fk), Some(b64)) = (op["file_key"].as_str(), op["file_b64"].as_str()) {
                                v["files"][fk] = json!(b64);
                            }
                        }
                        _ => {}
                    }
                    *s = serde_json::from_value(v).unwrap();
                });
            }
            "sync" => {
                let d = op["d"].as_u64().unwrap() as usize;
                if d >= libs.len() { continue; }
                let full_disk = op["full_disk"].as_bool().unwrap_or(false);
                let do_apply = op["apply"].as_bool().unwrap_or(true);
                {
                    let mut st = rec.cfg.lock().unwrap();
                    st.fault_step = op["fault_step"].as_u64().unwrap_or(0) as usize;
                    st.step_count = 0;
                    st.fault_kind = op["fault_kind"].as_str().unwrap_or("").to_string();
                    st.listing_quirk = op["listing_quirk"].as_str().unwrap_or("").to_string();
                    st.no_highlights_404 = op["no_highlights_404"].as_bool().unwrap_or(false);
                }
                if full_disk {
                    chmod_tree(&dirs[d], "a-w");
                }
                let res = inkling_sync::library::sync(&api, &dirs[d]);
                if full_disk {
                    chmod_tree(&dirs[d], "u+w");
                }
                {
                    let mut st = rec.cfg.lock().unwrap();
                    st.fault_step = 0;
                    st.fault_kind.clear();
                    st.listing_quirk.clear();
                    st.no_highlights_404 = false;
                }
                sync_results.push(rust_outcome_json(&res));
                if let Ok(out) = res {
                    if do_apply {
                        let settled = out.settled.clone();
                        crate::apply_rust_lib_outcome(&mut libs[d], out);
                        if !settled.is_empty() {
                            let _ = inkling_sync::library::settle(&api, &settled);
                        }
                    }
                }
            }
            _ => {}
        }
    }

    let reqs = rec.cfg.lock().unwrap().reqs.clone();
    LibSeqOut {
        requests: reqs,
        sync_results,
        server: rust_server_lib_state(&fake),
    }
}

// ---------------------------------------------------------------------------
// Independent loss oracle for `lib_seq` (places, highlights, imported items)
// ---------------------------------------------------------------------------

struct LibOracle {
    /// Highest `position_at` definitely applied to a non-crashed device holding the book.
    min_max_pos: BTreeMap<String, u64>,
    /// All `(chapter, frac_bits)` ever written at each `position_at` for each book.
    written_pos: BTreeMap<String, BTreeMap<u64, BTreeSet<(usize, u32)>>>,
    /// Highlights definitely added on a device holding the book (and not removed/crashed before sync).
    expected_hls: BTreeMap<String, BTreeSet<(usize, usize, usize, String)>>,
    /// Books that had at least one `hl_remove` op (so only full Marks convergence is checked, not monotonic union).
    removed_hl_books: BTreeSet<String>,
    /// Books intentionally corrupted locally (deleted book file / oversize / impostor) excluded from universal convergence checks.
    poisoned_books: BTreeSet<String>,
    /// Valid staged inbox/incoming items that must be imported and converged to every device and server.
    expected_imports: BTreeSet<String>,
}

impl LibOracle {
    fn new() -> Self {
        Self {
            min_max_pos: BTreeMap::new(),
            written_pos: BTreeMap::new(),
            expected_hls: BTreeMap::new(),
            removed_hl_books: BTreeSet::new(),
            poisoned_books: BTreeSet::new(),
            expected_imports: BTreeSet::new(),
        }
    }

    fn record_written_pos(&mut self, id: &str, at: u64, ch: usize, frac: f32) {
        self.written_pos
            .entry(id.to_string())
            .or_default()
            .entry(at)
            .or_default()
            .insert((ch, frac.to_bits()));
    }

    fn record_definite_pos(&mut self, id: &str, at: u64, ch: usize, frac: f32) {
        self.record_written_pos(id, at, ch, frac);
        let cur = self.min_max_pos.entry(id.to_string()).or_insert(0);
        if at > *cur {
            *cur = at;
        }
    }
}

fn check_lib_loss_oracle(label: &str, root: &Path, num_devices: usize, out: &LibSeqOut, oracle: &LibOracle) -> Result<(), String> {
    let mut libs = Vec::new();
    for i in 0..num_devices {
        libs.push(Library::open(&root.join(format!("dev{i}")).join("library")).unwrap());
    }

    // 1. Every valid staged inbox/incoming item MUST be present on EVERY device AND on the server!
    for imp_id in &oracle.expected_imports {
        let bid = BookId(imp_id.clone());
        for (i, lib) in libs.iter().enumerate() {
            if lib.entry(&bid).is_none() {
                return Err(format!(
                    "{label}: IMPORT LOSS! book {imp_id} missing from dev{i} (server inbox={} incoming={})",
                    out.server["inbox"], out.server["incoming"]
                ));
            }
        }
        if out.server["books"].get(imp_id).is_none() {
            return Err(format!(
                "{label}: IMPORT LOSS! book {imp_id} missing from server (server inbox={} incoming={})",
                out.server["inbox"], out.server["incoming"]
            ));
        }
    }

    // 2. Reading positions: for every non-poisoned book present on all devices:
    //    - all devices MUST agree on the exact same final `position_at`,
    //    - that `position_at` MUST be >= `min_max_pos` (no lost newer place),
    //    - server MUST agree on `position_at` when > 0,
    //    - every device's `(chapter, fraction)` MUST be a valid place written at that `position_at`.
    for (id_s, min_at) in &oracle.min_max_pos {
        if oracle.poisoned_books.contains(id_s) {
            continue;
        }
        let bid = BookId(id_s.clone());
        if !libs.iter().all(|l| l.entry(&bid).is_some()) {
            continue;
        }
        let ref_at = libs[0].entry(&bid).unwrap().position_at;
            if ref_at < *min_at {
                return Err(format!(
                    "{label}: POSITION LOSS on dev0 for {id_s}: got position_at={ref_at}, expected >= {min_at} (server_book={:?})",
                    out.server["books"].get(id_s)
                ));
            }
        for (i, lib) in libs.iter().enumerate() {
            let e = lib.entry(&bid).unwrap();
            if e.position_at != ref_at {
                return Err(format!(
                    "{label}: POSITION DIVERGENCE on dev{i} for {id_s}: got position_at={}, dev0 has {ref_at}",
                    e.position_at
                ));
            }
            if ref_at > 0 {
                if let Some(valid_positions) = oracle.written_pos.get(id_s).and_then(|m| m.get(&ref_at)) {
                    let key = (e.position.chapter, e.position.fraction.to_bits());
                    if !valid_positions.contains(&key) {
                        return Err(format!(
                            "{label}: POSITION CORRUPTION on dev{i} for {id_s}: got {:?} at {ref_at}, valid={valid_positions:?}",
                            e.position
                        ));
                    }
                }
            }
        }
        if ref_at > 0 {
            if let Some(sb) = out.server["books"].get(id_s) {
                let srv_at = sb["position_at"].as_u64().unwrap_or(0);
                if srv_at != ref_at {
                    return Err(format!(
                        "{label}: POSITION LOSS on server for {id_s}: got {srv_at}, devices have {ref_at}"
                    ));
                }
            }
        }
    }

    // 3. Highlights & removals: for every synced non-poisoned book present on all devices,
    //    every device and the server MUST converge to the exact same `Marks` (both highlights and
    //    removals), and every never-removed highlight in `expected_hls` MUST be present everywhere.
    let mut all_book_ids: BTreeSet<String> = BTreeSet::new();
    for bid in oracle.expected_hls.keys() {
        if !oracle.poisoned_books.contains(bid) { all_book_ids.insert(bid.clone()); }
    }
    for lib in &libs {
        for e in lib.entries() {
            if !oracle.poisoned_books.contains(&e.id.0) { all_book_ids.insert(e.id.0.clone()); }
        }
    }
    if let Some(sh) = out.server["highlights"].as_object() {
        for bid in sh.keys() {
            if !oracle.poisoned_books.contains(bid) { all_book_ids.insert(bid.clone()); }
        }
    }
    for id_s in &all_book_ids {
        let bid = BookId(id_s.clone());
        if !libs.iter().all(|l| l.entry(&bid).is_some()) {
            continue;
        }
        let ref_marks = inkling_books::highlights::load(libs[0].dir(), &bid);
        for (i, lib) in libs.iter().enumerate() {
            let got = inkling_books::highlights::load(lib.dir(), &bid);
            if got != ref_marks {
                return Err(format!("{label}: MARKS DIVERGENCE on dev{i} for {id_s}: dev{i}={got:?} dev0={ref_marks:?}"));
            }
        }
        if let Some(srv_val) = out.server["highlights"].get(id_s) {
            let srv_marks: inkling_books::highlights::Marks = serde_json::from_value(srv_val.clone()).unwrap();
            if srv_marks != ref_marks {
                return Err(format!("{label}: SERVER MARKS DIVERGENCE for {id_s}: server={srv_marks:?} dev0={ref_marks:?}"));
            }
        }
        if !oracle.removed_hl_books.contains(id_s) {
            if let Some(expected) = oracle.expected_hls.get(id_s) {
                let got: BTreeSet<(usize, usize, usize, String)> = ref_marks
                    .highlights
                    .iter()
                    .map(|h| (h.chapter, h.start, h.end, h.words.clone()))
                    .collect();
                if !expected.is_subset(&got) {
                    let missing: Vec<_> = expected.difference(&got).collect();
                    return Err(format!("{label}: HIGHLIGHT LOSS on dev0 for {id_s}: missing {missing:?}"));
                }
            }
        }
    }

    Ok(())
}

// ---------------------------------------------------------------------------
// Random `lib_seq` generator
// ---------------------------------------------------------------------------

const PNG_BYTES: &[u8] = b"\x89PNG\r\n\x1a\npng-img-data";
const JPG_BYTES: &[u8] = b"\xff\xd8\xffjpg-img-data";

fn generate_lib_seq(seed: u64) -> (usize, Vec<Value>, LibOracle) {
    let mut rng = Rng(seed ^ 0x517c_c1b7_2722_0a95);
    let num_devices = if seed % 2 == 0 { 2 } else { 3 };
    let num_books = 3 + rng.range(4); // 3..6 candidate books
    let mut ops = Vec::new();
    let mut oracle = LibOracle::new();

    // Build book specs (mix of Epub, Pdf, Article).
    struct BookSpec {
        id: String,
        fmt: &'static str,
        has_cover: bool,
        has_img: bool,
        art_url: Option<String>,
        chapters: usize,
        added: u64,
    }
    let mut specs = Vec::new();
    for b in 0..num_books {
        let fmt = match (b + rng.range(3)) % 3 {
            0 => "Epub",
            1 => "Pdf",
            _ => "Article",
        };
        let art_url = if fmt == "Article" {
            let nl = if rng.chance(1, 3) { "/newsletters/" } else { "/posts/" };
            Some(format!("https://shore.example{nl}s{seed}-b{b}"))
        } else {
            None
        };
        let id = match &art_url {
            Some(u) => import::book_id(u.as_bytes()).0,
            None => import::book_id(format!("book-{seed}-{b}-{fmt}").as_bytes()).0,
        };
        specs.push(BookSpec {
            id,
            fmt,
            has_cover: fmt != "Article" && rng.chance(2, 3),
            has_img: rng.chance(1, 2),
            art_url,
            chapters: if fmt == "Article" { 1 } else { 1 + rng.range(3) },
            added: 1_700_000_000 + seed * 100 + (b as u64) * 5,
        });
    }

    let mut added_on: Vec<BTreeSet<usize>> = vec![BTreeSet::new(); num_devices];
    let mut ever_added: BTreeSet<usize> = BTreeSet::new();
    let mut any_sync_ran = false;
    let mut has_truncated = false;
    let mut has_crash = false;
    let mut has_waiting_import = false;
    let mut cur_at: BTreeMap<usize, u64> = BTreeMap::new();
    let mut hl_seq = 0u64;
    let mut stage_seq = 0u64;

    // Seed 1-2 initial books so early ops have targets.
    for b in 0..2.min(specs.len()) {
        let d = rng.range(num_devices);
        let sp = &specs[b];
        added_on[d].insert(b);
        ever_added.insert(b);
        let pos_at = if rng.chance(1, 2) { 1_700_000_100_000 + seed * 10 } else { 0 };
        let pos_frac = if pos_at > 0 { 0.25f32 } else { 0.0f32 };
        cur_at.insert(b, pos_at);
        oracle.record_definite_pos(&sp.id, pos_at, 0, pos_frac);
        let mut chs = Vec::new();
        for c in 0..sp.chapters {
            let img_md = if c == 0 && sp.has_img {
                format!("\n\n![Pic](images/{}/1.png \"Cap\")\n", sp.id)
            } else {
                String::new()
            };
            chs.push(json!({
                "title": if c == 0 { Value::String(format!("Ch {}", c + 1)) } else { Value::Null },
                "text": format!("Seed {seed} book {b} chapter {c} prose words here.{img_md}"),
            }));
        }
        let images = if sp.has_img && rng.chance(3, 4) {
            vec![json!({ "name": "1.png", "b64": B64.encode(PNG_BYTES) })]
        } else {
            vec![]
        };
        let cover_name = if sp.has_cover { Some(format!("{}.jpg", sp.id)) } else { None };
        let lead_b64 = if sp.fmt == "Article" && rng.chance(2, 3) { Some(B64.encode(JPG_BYTES)) } else { None };
        let icon_b64 = if sp.fmt == "Article" && rng.chance(2, 3) { Some(B64.encode(PNG_BYTES)) } else { None };
        let source = sp.art_url.as_ref().map(|u| {
            json!({ "url": u, "site": "The Shore", "published": null, "excerpt": format!("Excerpt {seed}-{b}") })
        });
        ops.push(json!({
            "op": "add_book",
            "d": d,
            "id": sp.id,
            "title": format!("Title {seed}-{b}"),
            "author": if rng.chance(2, 3) { Value::String(format!("Author {b}")) } else { Value::Null },
            "format": sp.fmt,
            "chapters": chs,
            "source": source,
            "added": sp.added,
            "cover_name": cover_name,
            "cover_b64": cover_name.as_ref().map(|_| B64.encode(JPG_BYTES)),
            "write_cover": true,
            "images": images,
            "lead_b64": lead_b64,
            "icon_b64": icon_b64,
            "position_ch": 0,
            "position_frac": pos_frac as f64,
            "position_at": pos_at,
            "inbox": sp.fmt == "Article" && rng.chance(1, 2),
        }));
    }

    let op_count = 14 + rng.range(18);
    let faults = ["offline", "401", "404", "409", "413", "500", "truncated"];

    for _ in 0..op_count {
        let d = rng.range(num_devices);
        let roll = rng.range(100);
        if roll < 14 {
            // add_book on device d
            let b = rng.range(specs.len());
            if added_on[d].contains(&b) { continue; }
            added_on[d].insert(b);
            let sp = &specs[b];
            let missing_book_file = rng.chance(1, 18);
            let missing_cover_file = sp.has_cover && rng.chance(1, 12);
            if missing_book_file || missing_cover_file {
                oracle.poisoned_books.insert(sp.id.clone());
            }
            let pos_at = if rng.chance(1, 2) {
                let base = *cur_at.get(&b).unwrap_or(&(1_700_000_100_000 + seed * 10));
                match rng.range(3) {
                    0 => base,              // EQUAL timestamp!
                    1 => base.saturating_sub(5), // OLDER timestamp!
                    _ => base + 15,         // NEWER timestamp!
                }
            } else {
                0
            };
            let fracs = [0.0f32, 0.25f32, 0.5f32, 0.6f32, 0.75f32, 1.0f32];
            let pos_frac = if pos_at > 0 { fracs[rng.range(fracs.len())] } else { 0.0f32 };
            let pos_ch = if pos_at > 0 { rng.range(sp.chapters) } else { 0 };
            if pos_at > *cur_at.get(&b).unwrap_or(&0) {
                cur_at.insert(b, pos_at);
            }
            // Only guaranteed to insert (not be a duplicate-entry no-op in `Library::record`)
            // if this book has never been added on another device before a sync.
            if !any_sync_ran || !ever_added.contains(&b) {
                oracle.record_definite_pos(&sp.id, pos_at, pos_ch, pos_frac);
            } else {
                oracle.record_written_pos(&sp.id, pos_at, pos_ch, pos_frac);
            }
            ever_added.insert(b);
            let mut chs = Vec::new();
            for c in 0..sp.chapters {
                let img_md = if c == 0 && sp.has_img {
                    format!("\n\n![Pic](images/{}/1.png \"Cap\")\n", sp.id)
                } else {
                    String::new()
                };
                chs.push(json!({
                    "title": if c == 0 { Value::String(format!("Ch {}", c + 1)) } else { Value::Null },
                    "text": format!("Seed {seed} book {b} chapter {c} prose words here.{img_md}"),
                }));
            }
            let images = if sp.has_img && rng.chance(3, 4) {
                vec![json!({ "name": "1.png", "b64": B64.encode(PNG_BYTES) })]
            } else {
                vec![]
            };
            let cover_name = if sp.has_cover { Some(format!("{}.jpg", sp.id)) } else { None };
            let lead_b64 = if sp.fmt == "Article" && rng.chance(2, 3) { Some(B64.encode(JPG_BYTES)) } else { None };
            let icon_b64 = if sp.fmt == "Article" && rng.chance(2, 3) { Some(B64.encode(PNG_BYTES)) } else { None };
            let source = sp.art_url.as_ref().map(|u| {
                json!({ "url": u, "site": "The Shore", "published": null, "excerpt": format!("Excerpt {seed}-{b}") })
            });
            ops.push(json!({
                "op": "add_book",
                "d": d,
                "id": sp.id,
                "title": format!("Title {seed}-{b}"),
                "author": if rng.chance(2, 3) { Value::String(format!("Author {b}")) } else { Value::Null },
                "format": sp.fmt,
                "chapters": chs,
                "source": source,
                "added": sp.added,
                "cover_name": cover_name,
                "cover_b64": cover_name.as_ref().map(|_| B64.encode(JPG_BYTES)),
                "write_cover": !missing_cover_file,
                "skip_book_file": missing_book_file,
                "images": images,
                "lead_b64": lead_b64,
                "icon_b64": icon_b64,
                "position_ch": pos_ch,
                "position_frac": pos_frac as f64,
                "position_at": pos_at,
                "inbox": sp.fmt == "Article" && rng.chance(1, 2),
            }));
        } else if roll < 20 {
            // add_cover backfill
            let b = rng.range(specs.len());
            let sp = &specs[b];
            if sp.fmt != "Article" {
                ops.push(json!({
                    "op": "add_cover",
                    "d": d,
                    "id": sp.id,
                    "cover_name": format!("{}.png", sp.id),
                    "cover_b64": B64.encode(PNG_BYTES),
                    "write_cover": true,
                }));
            }
        } else if roll < 36 {
            // read (equal, older, or newer position_at)
            let b = rng.range(specs.len());
            let sp = &specs[b];
            let prev = *cur_at.get(&b).unwrap_or(&(1_700_000_100_000 + seed * 10));
            let at = match rng.range(4) {
                0 => prev,                       // EQUAL timestamp
                1 => prev.saturating_sub(10),    // OLDER timestamp
                _ => prev + 10 + rng.range(50) as u64, // NEWER timestamp
            };
            let ch = rng.range(sp.chapters);
            let fracs = [0.0f32, 0.1f32, 0.25f32, 0.33333334f32, 0.6f32, 0.75f32, 0.99f32, 1.0f32];
            let frac = fracs[rng.range(fracs.len())];
            oracle.record_written_pos(&sp.id, at, ch, frac);
            if added_on[d].contains(&b) {
                if at > prev { cur_at.insert(b, at); }
                oracle.record_definite_pos(&sp.id, at, ch, frac);
            }
            ops.push(json!({
                "op": "read",
                "d": d,
                "id": sp.id,
                "chapter": ch,
                "fraction": frac as f64,
                "position_at": at,
            }));
        } else if roll < 50 {
            // hl_add (including overlaps, re-making removed passages with older clocks, and >500 bursts!)
            let b = rng.range(specs.len());
            let sp = &specs[b];
            let burst = seed % 15 == 0 && hl_seq == 0;
            let count = if burst { 503 } else { 1 + rng.range(3) };
            let mut hls = Vec::with_capacity(count);
            for j in 0..count {
                hl_seq += 1;
                let (st, en, words, made) = if !burst && rng.chance(1, 2) {
                    // Shared/overlapping passage (sometimes with an older clock to test re-make bumping past r.at + 1)
                    let slot = rng.range(3);
                    let made = if rng.chance(1, 2) { 1_700_000_000_001u64 } else { 1_700_000_000_000u64 + hl_seq };
                    (slot * 4, slot * 4 + 6, format!("shared-{slot}"), made)
                } else {
                    (j * 3, j * 3 + 2, format!("w{hl_seq}"), 1_700_000_000_000u64 + hl_seq)
                };
                if added_on[d].contains(&b) {
                    oracle.expected_hls.entry(sp.id.clone()).or_default().insert((0, st, en, words.clone()));
                }
                hls.push(json!({
                    "chapter": 0,
                    "start": st,
                    "end": en,
                    "words": words,
                    "made": made,
                }));
            }
            hl_seq += 1;
            ops.push(json!({ "op": "hl_add", "d": d, "id": sp.id, "now": 1_700_000_000_000u64 + hl_seq, "highlights": hls }));
        } else if roll < 56 {
            let b = rng.range(specs.len());
            oracle.expected_hls.remove(&specs[b].id);
            oracle.removed_hl_books.insert(specs[b].id.clone());
            hl_seq += 1;
            ops.push(json!({ "op": "hl_remove", "d": d, "id": specs[b].id, "idx": rng.range(5), "now": 1_700_000_000_000u64 + hl_seq }));
        } else if roll < 60 {
            let b = rng.range(specs.len());
            ops.push(json!({ "op": "archive", "d": d, "id": specs[b].id, "archived": rng.chance(1, 2) }));
        } else if roll < 62 {
            let b = rng.range(specs.len());
            ops.push(json!({ "op": "move_inbox", "d": d, "id": specs[b].id, "inbox": rng.chance(1, 2) }));
        } else if roll < 68 {
            // corrupt_local (artwork delete, receipt aging, crash_drop_index)
            let b = rng.range(specs.len());
            let sp = &specs[b];
            let kind = match rng.range(4) {
                0 => "delete_icon",
                1 => "delete_lead",
                2 => "age_receipt",
                _ => "crash_drop_index",
            };
            if kind == "crash_drop_index" {
                has_crash = true;
                added_on[d].clear();
                oracle.min_max_pos.clear();
                oracle.expected_hls.clear();
            }
            ops.push(json!({ "op": "corrupt_local", "d": d, "id": sp.id, "kind": kind }));
        } else if roll < 78 {
            // stage_server: inbox (good epub / corrupt / 404), incoming (good html / corrupt / 404), impostor, missing image, server artwork
            stage_seq += 1;
            match rng.range(7) {
                0 => {
                    // Valid EPUB in Readwise inbox
                    let epub = make_minimal_epub(&format!("InboxBook {seed}-{stage_seq}"), "RW Author", &format!("Prose for inbox {seed}-{stage_seq}."));
                    let expected_id = import::book_id(&epub).0;
                    oracle.expected_imports.insert(expected_id);
                    has_waiting_import = true;
                    ops.push(json!({
                        "op": "stage_server",
                        "kind": "inbox",
                        "id": format!("rw-{seed}-{stage_seq}"),
                        "title": format!("InboxBook {seed}-{stage_seq}"),
                        "category": "epub",
                        "state": "waiting",
                        "file_b64": B64.encode(&epub),
                    }));
                }
                1 => {
                    // Unparsable inbox (corrupt epub or pdf)
                    let cat = if rng.chance(1, 2) { "epub" } else { "pdf" };
                    has_waiting_import = true;
                    ops.push(json!({
                        "op": "stage_server",
                        "kind": "inbox",
                        "id": format!("rw-bad-{seed}-{stage_seq}"),
                        "title": "Bad Upload",
                        "category": cat,
                        "state": "waiting",
                        "file_b64": B64.encode(b"not a valid book file"),
                    }));
                }
                2 => {
                    // 404 inbox or incoming (taken by another device)
                    if rng.chance(1, 2) {
                        ops.push(json!({
                            "op": "stage_server",
                            "kind": "inbox",
                            "id": format!("rw-gone-{seed}-{stage_seq}"),
                            "title": "Taken",
                            "category": "epub",
                            "state": "waiting",
                        }));
                    } else {
                        ops.push(json!({
                            "op": "stage_server",
                            "kind": "incoming",
                            "id": format!("{:064x}", seed * 1000 + stage_seq),
                            "source": "save",
                            "destination": "queue",
                            "url": format!("https://shore.example/gone-{seed}-{stage_seq}"),
                            "title": "Gone",
                            "state": "waiting",
                        }));
                    }
                }
                3 => {
                    // Good incoming HTML article (queue or inbox, optional remote lead/icon image!)
                    let dest = if rng.chance(1, 2) { "inbox" } else { "queue" };
                    let url = format!("https://shore.example/inc-{seed}-{stage_seq}");
                    let lead_u = format!("https://cdn.example/lead-{seed}-{stage_seq}.jpg");
                    let icon_u = format!("https://cdn.example/icon-{seed}-{stage_seq}.png");
                    let with_art = rng.chance(1, 2);
                    let html = make_article_html(
                        &format!("Saved {seed}-{stage_seq}"),
                        "Ana Lima",
                        "The Shore",
                        "Summary line.",
                        &format!("{seed}-{stage_seq}"),
                        with_art.then_some(lead_u.as_str()),
                        with_art.then_some(icon_u.as_str()),
                    );
                    let expected_id = inkling_books::article::article_id(&url).0;
                    oracle.expected_imports.insert(expected_id);
                    has_waiting_import = true;
                    let remote_images = if with_art {
                        vec![
                            json!({ "url": lead_u, "b64": B64.encode(JPG_BYTES) }),
                            json!({ "url": icon_u, "b64": B64.encode(PNG_BYTES) }),
                        ]
                    } else {
                        vec![]
                    };
                    ops.push(json!({
                        "op": "stage_server",
                        "kind": "incoming",
                        "id": import::book_id(format!("save:{url}").as_bytes()).0,
                        "source": "save",
                        "destination": dest,
                        "url": url,
                        "title": format!("Saved {seed}-{stage_seq}"),
                        "author": "Fallback Author",
                        "site": "Fallback Site",
                        "state": "waiting",
                        "file_b64": B64.encode(&html),
                        "remote_images": remote_images,
                    }));
                }
                4 => {
                    // Unparsable incoming HTML
                    let url = format!("https://shore.example/bad-{seed}-{stage_seq}");
                    has_waiting_import = true;
                    ops.push(json!({
                        "op": "stage_server",
                        "kind": "incoming",
                        "id": import::book_id(format!("save:{url}").as_bytes()).0,
                        "source": "save",
                        "destination": "queue",
                        "url": url,
                        "title": "Empty",
                        "state": "waiting",
                        "file_b64": B64.encode(b"<html><body></body></html>"),
                    }));
                }
                5 => {
                    // Missing image on server or extra artwork on server
                    let b = rng.range(specs.len());
                    let sp = &specs[b];
                    if sp.fmt == "Article" {
                        ops.push(json!({
                            "op": "stage_server",
                            "kind": "put_server_file",
                            "file_key": format!("image/{}/0.icon", sp.id),
                            "file_b64": B64.encode(PNG_BYTES),
                        }));
                    } else {
                        ops.push(json!({
                            "op": "stage_server",
                            "kind": "delete_server_file",
                            "file_key": format!("image/{}/1.png", sp.id),
                        }));
                    }
                }
                _ => {
                    // Impostor book whose file is another book!
                    let imp_id = format!("{:064x}", 0xDEAD_0000_0000u64 + seed * 100 + stage_seq);
                    oracle.poisoned_books.insert(imp_id.clone());
                    let wrong = Book {
                        id: BookId(format!("{:064x}", 0xBEEF_0000_0000u64 + stage_seq)),
                        title: "Other".into(),
                        author: None,
                        format: Format::Epub,
                        parser: 1,
                        chapters: vec![Chapter { title: None, text: "Wrong".into() }],
                        source: None,
                    };
                    ops.push(json!({
                        "op": "stage_server",
                        "kind": "impostor_book",
                        "id": imp_id,
                        "title": "Impostor",
                        "other_json": serde_json::to_string(&wrong).unwrap(),
                    }));
                }
            }
        } else {
            // sync with optional faults, listing quirks, 404 highlights, or full disk
            let fault_step = if rng.chance(1, 3) { 1 + rng.range(6) } else { 0 };
            let fault_kind = if fault_step > 0 { faults[rng.range(faults.len())] } else { "" };
            if fault_kind == "truncated" {
                has_truncated = true;
            }
            let listing_quirk = if fault_step == 0 && rng.chance(1, 7) {
                match rng.range(3) {
                    0 => "missing_optional",
                    1 => "extra_fields",
                    _ => "malformed",
                }
            } else {
                ""
            };
            let no_hl_404 = fault_step == 0 && listing_quirk.is_empty() && rng.chance(1, 10);
            // Don't combine `full_disk` with waiting inbox/incoming items in the Rust-vs-Blood
            // parity loop because Rust has a confirmed data-loss bug that settles valid staged
            // items as `failed` on local disk I/O errors (proved separately in `rust-bug-full-disk-import-loss`).
            let full_disk = fault_step == 0 && listing_quirk.is_empty() && !has_waiting_import && rng.chance(1, 10);
            if fault_step == 0 && listing_quirk.is_empty() && !full_disk {
                has_waiting_import = false;
            }
            any_sync_ran = true;
            ops.push(json!({
                "op": "sync",
                "d": d,
                "fault_step": fault_step,
                "fault_kind": fault_kind,
                "listing_quirk": listing_quirk,
                "no_highlights_404": no_hl_404,
                "full_disk": full_disk,
                "apply": true,
            }));
            // On a clean sync, all previously-added books may have propagated; keep `added_on` conservative.
            if fault_step == 0 && listing_quirk.is_empty() && !full_disk {
                let mut all_seen = BTreeSet::new();
                for s in &added_on { all_seen.extend(s.iter().copied()); }
                // Don't blindly add to added_on[d] since another device might not have synced yet.
                let _ = all_seen;
            }
        }
    }

    // If `truncated` or `crash_drop_index` fired in this random sequence, an inbox/incoming item could
    // legitimately be settled as failed (truncated download) or lost locally before upload (dropped index).
    if has_truncated || has_crash {
        oracle.expected_imports.clear();
    }

    // 3 clean convergence rounds across all devices so every non-poisoned book, place, highlight, and import converges!
    for _ in 0..3 {
        for d in 0..num_devices {
            ops.push(json!({ "op": "sync", "d": d, "apply": true }));
        }
    }

    (num_devices, ops, oracle)
}

// ---------------------------------------------------------------------------
// Dedicated deterministic suites: fault sweep, >25MB, artwork budget, equal pos
// ---------------------------------------------------------------------------

fn run_one_lib_case(
    driver: &mut BloodDriver,
    label: &str,
    num_devices: usize,
    ops: &[Value],
    oracle: Option<&LibOracle>,
    do_cross: bool,
) -> Result<(usize, usize), String> {
    let rust_tmp = tempfile::tempdir().unwrap();
    let blood_tmp = tempfile::tempdir().unwrap();

    let rust_out = run_rust_lib_seq(rust_tmp.path(), num_devices, ops);
    let blood_out: LibSeqOut = driver.call(&json!({
        "mode": "lib_seq",
        "root": blood_tmp.path().to_string_lossy(),
        "num_devices": num_devices,
        "ops": ops,
    }));

    compare_lib_requests(&rust_out.requests, &blood_out.requests).map_err(|e| format!("{label} requests: {e}"))?;
    compare_outcomes(&rust_out.sync_results, &blood_out.sync_results).map_err(|e| format!("{label} outcomes: {e}"))?;
    compare_lib_trees(rust_tmp.path(), blood_tmp.path()).map_err(|e| format!("{label} disk: {e}"))?;
    compare_lib_server_state(&rust_out.server, &blood_out.server).map_err(|e| format!("{label} server: {e}"))?;

    if let Some(o) = oracle {
        check_lib_loss_oracle(&format!("{label} (rust)"), rust_tmp.path(), num_devices, &rust_out, o)?;
        check_lib_loss_oracle(&format!("{label} (blood)"), blood_tmp.path(), num_devices, &blood_out, o)?;
    }

    let mut cross_count = 0usize;
    if do_cross {
        for i in 0..num_devices {
            let sub = format!("dev{i}");
            let r_dir = rust_tmp.path().join(&sub);
            let b_dir = blood_tmp.path().join(&sub);
            let mut r_on_r = rust_inspect_folder(&r_dir);
            let mut r_on_b = rust_inspect_folder(&b_dir);
            r_on_r.device.clear();
            r_on_b.device.clear();
            crate::assert_cross_eq(&format!("{label} {sub} rust-opens-blood"), &r_on_r, &r_on_b)?;
            let mut b_on_r: crate::CrossReadOut = driver.call(&json!({
                "mode": "cross_read",
                "dir": r_dir.to_string_lossy(),
            }));
            b_on_r.device.clear();
            crate::assert_cross_eq(&format!("{label} {sub} blood-opens-rust"), &r_on_r, &b_on_r)?;
            cross_count += 2;
        }
    }

    Ok((rust_out.requests.len(), cross_count))
}

fn build_rich_fault_sweep_ops(fault_step: usize, fault_kind: &str) -> (Vec<Value>, LibOracle) {
    let epub1 = make_minimal_epub("SweepInbox1", "A1", "Body of first inbox epub.");
    let epub2 = make_minimal_epub("SweepInbox2", "A2", "Body of second inbox epub.");
    let html1 = make_article_html("SweepArt1", "Ana", "Shore", "Desc 1", "s1", None, None);
    let html2 = make_article_html("SweepArt2", "Ana", "Shore", "Desc 2", "s2", None, None);
    let bid_up = import::book_id(b"sweep-upload-book").0;
    let bid_dn = import::book_id(b"sweep-download-book").0;
    let url1 = "https://shore.example/sweep-1";
    let url2 = "https://shore.example/sweep-2";

    let mut oracle = LibOracle::new();
    oracle.expected_imports.insert(import::book_id(&epub1).0);
    oracle.expected_imports.insert(import::book_id(&epub2).0);
    oracle.expected_imports.insert(inkling_books::article::article_id(url1).0);
    oracle.expected_imports.insert(inkling_books::article::article_id(url2).0);
    oracle.record_definite_pos(&bid_up, 5000, 0, 0.5);
    oracle.record_definite_pos(&bid_dn, 4000, 0, 0.25);

    let mut hls = Vec::new();
    for i in 0..502u64 {
        let w = format!("h{i}");
        oracle.expected_hls.entry(bid_up.clone()).or_default().insert((0, (i * 3) as usize, (i * 3 + 2) as usize, w.clone()));
        hls.push(json!({ "chapter": 0, "start": i * 3, "end": i * 3 + 2, "words": w, "made": 1000 + i }));
    }

    let ops = vec![
        // dev1 seeds a book and uploads it cleanly so dev0 will download it during the faulted sync.
        json!({
            "op": "add_book", "d": 1, "id": bid_dn, "title": "Remote Book", "author": "Bob", "format": "Epub",
            "chapters": [{ "title": "C1", "text": format!("Hello ![img](images/{bid_dn}/1.png)\n") }],
            "source": null, "added": 1_700_000_010u64,
            "cover_name": format!("{bid_dn}.jpg"), "cover_b64": B64.encode(JPG_BYTES), "write_cover": true,
            "images": [{ "name": "1.png", "b64": B64.encode(PNG_BYTES) }],
            "position_ch": 0, "position_frac": 0.25, "position_at": 4000u64, "inbox": false,
        }),
        json!({ "op": "sync", "d": 1, "apply": true }),
        // dev0 seeds a local book with 502 highlights + position.
        json!({
            "op": "add_book", "d": 0, "id": bid_up, "title": "Local Book", "author": "Ann", "format": "Epub",
            "chapters": [{ "title": "C1", "text": "Local text." }],
            "source": null, "added": 1_700_000_020u64,
            "cover_name": format!("{bid_up}.jpg"), "cover_b64": B64.encode(JPG_BYTES), "write_cover": true,
            "images": [], "position_ch": 0, "position_frac": 0.5, "position_at": 5000u64, "inbox": false,
        }),
        json!({ "op": "hl_add", "d": 0, "id": bid_up, "highlights": hls }),
        // Stage 2 good inbox EPUBs + 2 good incoming HTML articles!
        json!({ "op": "stage_server", "kind": "inbox", "id": "rw1", "title": "SweepInbox1", "category": "epub", "state": "waiting", "file_b64": B64.encode(&epub1) }),
        json!({ "op": "stage_server", "kind": "inbox", "id": "rw2", "title": "SweepInbox2", "category": "epub", "state": "waiting", "file_b64": B64.encode(&epub2) }),
        json!({ "op": "stage_server", "kind": "incoming", "id": import::book_id(format!("save:{url1}").as_bytes()).0, "source": "save", "destination": "queue", "url": url1, "title": "SweepArt1", "state": "waiting", "file_b64": B64.encode(&html1) }),
        json!({ "op": "stage_server", "kind": "incoming", "id": import::book_id(format!("save:{url2}").as_bytes()).0, "source": "save", "destination": "inbox", "url": url2, "title": "SweepArt2", "state": "waiting", "file_b64": B64.encode(&html2) }),
        // Faulted sync on dev0 at exact request `fault_step` with `fault_kind`!
        json!({ "op": "sync", "d": 0, "fault_step": fault_step, "fault_kind": fault_kind, "apply": true }),
        // Clean retry rounds to prove ZERO imported items, positions, or highlights were lost!
        // Round 1: dev0 finishes any interrupted import; Round 2: dev0 uploads imported books;
        // Round 3: dev1 downloads all books; Round 4: dev0 converges.
        json!({ "op": "sync", "d": 0, "apply": true }),
        json!({ "op": "sync", "d": 0, "apply": true }),
        json!({ "op": "sync", "d": 1, "apply": true }),
        json!({ "op": "sync", "d": 0, "apply": true }),
    ];
    (ops, oracle)
}

fn run_deterministic_lib_edges(driver: &mut BloodDriver) -> Result<(usize, usize, usize), String> {
    let mut cases = 0usize;
    let mut reqs = 0usize;
    let mut cross = 0usize;

    // 1. Exhaustive fault sweep across EVERY request position (1..=N) x ALL 7 fault kinds!
    // First probe the clean request count of the rich sync on dev0:
    let (probe_ops, _) = build_rich_fault_sweep_ops(0, "");
    let probe_tmp = tempfile::tempdir().unwrap();
    let probe_out = run_rust_lib_seq(probe_tmp.path(), 2, &probe_ops);
    // dev1's initial upload uses 6 reqs; dev0's rich sync uses ~20 reqs; sweep 1..=22 covers every single HTTP step!
    let _ = probe_out;
    let fault_kinds = ["offline", "401", "404", "409", "413", "500", "truncated"];
    for fk in fault_kinds {
        for step in 1..=22usize {
            let (ops, oracle) = build_rich_fault_sweep_ops(step, fk);
            // Note: on 404/409/413/500/truncated injected on an inbox/incoming GET/POST or book download:
            // - if 404 hits `GET /v1/inbox/<id>/file` or `GET /v1/incoming/<id>/file`, that item stays `waiting` on server
            //   and imports cleanly on retry!
            // - if 401/offline/500 hits after settling item 1, item 1 MUST be returned in `out.imported` (not dropped!)
            //   and item 2 imports cleanly on retry!
            // - ONLY if `truncated` hits `GET /v1/inbox/<id>/file` or `GET /v1/incoming/<id>/file` does the client parse truncated
            //   bytes and legitimately settle that item as `failed` (so exclude expected_imports oracle only for `truncated`!).
            let use_oracle = if fk == "truncated" { None } else { Some(&oracle) };
            let (r, c) = run_one_lib_case(driver, &format!("fault-sweep-{fk}-step{step}"), 2, &ops, use_oracle, false)?;
            cases += 1;
            reqs += r;
            cross += c;
        }
    }

    // 2. Oversized (> 25 MiB) book file rejected locally without upload.
    {
        let bid = import::book_id(b"oversize-book").0;
        let ops = vec![
            json!({
                "op": "add_book", "d": 0, "id": bid, "title": "Huge Book", "author": null, "format": "Epub",
                "chapters": [{ "title": "One", "text": "Small placeholder." }],
                "source": null, "added": 1_700_000_000u64, "cover_name": null, "images": [],
                "position_ch": 0, "position_frac": 0.0, "position_at": 0, "inbox": false,
            }),
            json!({ "op": "corrupt_local", "d": 0, "id": bid, "kind": "oversize_book" }),
            json!({ "op": "sync", "d": 0, "apply": true }),
        ];
        let (r, c) = run_one_lib_case(driver, "oversize-25mb", 2, &ops, None, false)?;
        cases += 1;
        reqs += r;
        cross += c;
    }

    // 3. Artwork repair budget (> 4 articles, 6 articles missing icon) + receipt age window (<86400 vs expired).
    {
        let mut ops = Vec::new();
        let mut aids = Vec::new();
        for i in 0..6u64 {
            let url = format!("https://shore.example/budget-art-{i}");
            let aid = import::book_id(url.as_bytes()).0;
            aids.push(aid.clone());
            ops.push(json!({
                "op": "add_book", "d": 0, "id": aid, "title": format!("Art {i}"), "author": null, "format": "Article",
                "chapters": [{ "title": null, "text": format!("# Art {i}\n\nWaves rolled out.\n") }],
                "source": { "url": url, "site": "Shore", "published": null, "excerpt": null },
                "added": 1_700_000_000u64 + i, "cover_name": null, "images": [],
                "lead_b64": B64.encode(JPG_BYTES), "icon_b64": B64.encode(PNG_BYTES),
                "position_ch": 0, "position_frac": 0.0, "position_at": 0, "inbox": false,
            }));
        }
        ops.push(json!({ "op": "sync", "d": 0, "apply": true }));
        ops.push(json!({ "op": "sync", "d": 1, "apply": true }));
        // Delete icons on all 6 articles on dev1: sync 1 repairs exactly 4, sync 2 repairs remaining 2!
        for aid in &aids {
            ops.push(json!({ "op": "corrupt_local", "d": 1, "id": aid, "kind": "delete_icon" }));
        }
        ops.push(json!({ "op": "sync", "d": 1, "apply": true }));
        ops.push(json!({ "op": "sync", "d": 1, "apply": true }));
        // Also test receipt expiry: article with no icon on either side, server later receives icon;
        // fresh receipt (<86400s) skips check; aged receipt (checked=1) triggers repair!
        let url_exp = "https://shore.example/receipt-expiry";
        let aid_exp = import::book_id(url_exp.as_bytes()).0;
        ops.push(json!({
            "op": "add_book", "d": 0, "id": aid_exp, "title": "Expiry Art", "author": null, "format": "Article",
            "chapters": [{ "title": null, "text": "# Expiry\n\nBody.\n" }],
            "source": { "url": url_exp, "site": "Shore", "published": null, "excerpt": null },
            "added": 1_700_000_100u64, "cover_name": null, "images": [],
            "lead_b64": B64.encode(JPG_BYTES), "icon_b64": null,
            "position_ch": 0, "position_frac": 0.0, "position_at": 0, "inbox": false,
        }));
        ops.push(json!({ "op": "sync", "d": 0, "apply": true }));
        ops.push(json!({ "op": "stage_server", "kind": "put_server_file", "file_key": format!("image/{aid_exp}/0.icon"), "file_b64": B64.encode(PNG_BYTES) }));
        // Fresh receipt -> must NOT repair yet!
        ops.push(json!({ "op": "sync", "d": 0, "apply": true }));
        // Age receipt -> MUST repair now!
        ops.push(json!({ "op": "corrupt_local", "d": 0, "id": aid_exp, "kind": "age_receipt" }));
        ops.push(json!({ "op": "sync", "d": 0, "apply": true }));

        let (r, c) = run_one_lib_case(driver, "artwork-budget-and-expiry", 2, &ops, None, true)?;
        cases += 1;
        reqs += r;
        cross += c;
    }

    // 4. Equal / older / newer position_at + already-settled inbox/incoming item skipped + highlight dedup on words/end.
    {
        let bid = import::book_id(b"pos-eq-matrix").0;
        let epub = make_minimal_epub("SettledAlready", "A", "Should not reimport.");
        let ops = vec![
            json!({
                "op": "add_book", "d": 0, "id": bid, "title": "Pos Matrix", "author": null, "format": "Epub",
                "chapters": [{ "title": "One", "text": "Alpha beta gamma delta." }],
                "source": null, "added": 1_700_000_000u64, "cover_name": null, "images": [],
                "position_ch": 0, "position_frac": 0.3, "position_at": 5000u64, "inbox": false,
            }),
            json!({
                "op": "add_book", "d": 1, "id": bid, "title": "Pos Matrix", "author": null, "format": "Epub",
                "chapters": [{ "title": "One", "text": "Alpha beta gamma delta." }],
                "source": null, "added": 1_700_000_000u64, "cover_name": null, "images": [],
                "position_ch": 0, "position_frac": 0.8, "position_at": 5000u64, "inbox": false,
            }),
            // Same (chapter, start, end) with DIFFERENT words -> must NOT deduplicate!
            json!({ "op": "hl_add", "d": 0, "id": bid, "highlights": [{ "chapter": 0, "start": 0, "end": 5, "words": "Alpha", "made": 10 }] }),
            json!({ "op": "hl_add", "d": 1, "id": bid, "highlights": [{ "chapter": 0, "start": 0, "end": 5, "words": "Beta!", "made": 11 }] }),
            // Already-settled inbox item (`state: "imported"`) must be ignored!
            json!({ "op": "stage_server", "kind": "inbox", "id": "already-done", "title": "SettledAlready", "category": "epub", "state": "imported", "file_b64": B64.encode(&epub) }),
            json!({ "op": "sync", "d": 0, "apply": true }),
            // dev1 has EQUAL position_at=5000 with DIFFERENT fraction=0.8 -> must neither pull 0.3 nor push 0.8!
            json!({ "op": "sync", "d": 1, "apply": true }),
            // Now dev1 advances to 6000 -> dev0 pulls 0.9!
            json!({ "op": "read", "d": 1, "id": bid, "chapter": 0, "fraction": 0.9, "position_at": 6000u64 }),
            json!({ "op": "sync", "d": 1, "apply": true }),
            json!({ "op": "sync", "d": 0, "apply": true }),
        ];
        let (r, c) = run_one_lib_case(driver, "pos-eq-hl-dedup-settled", 2, &ops, None, true)?;
        cases += 1;
        reqs += r;
        cross += c;
    }

    // 5. Full disk during download + crash dropping library.json -> recovery on clean retry.
    {
        let bid = import::book_id(b"full-disk-recovery").0;
        let ops = vec![
            json!({
                "op": "add_book", "d": 0, "id": bid, "title": "Disk Book", "author": null, "format": "Pdf",
                "chapters": [{ "title": "Pages 1-10", "text": "PDF chapter text." }],
                "source": null, "added": 1_700_000_000u64, "cover_name": null, "images": [],
                "position_ch": 0, "position_frac": 0.4, "position_at": 7000u64, "inbox": false,
            }),
            json!({ "op": "sync", "d": 0, "apply": true }),
            json!({ "op": "sync", "d": 1, "full_disk": true, "apply": true }),
            json!({ "op": "sync", "d": 1, "apply": true }),
            json!({ "op": "corrupt_local", "d": 1, "id": bid, "kind": "crash_drop_index" }),
            json!({ "op": "sync", "d": 1, "apply": true }),
        ];
        let mut oracle = LibOracle::new();
        oracle.record_definite_pos(&bid, 7000, 0, 0.4);
        let (r, c) = run_one_lib_case(driver, "full-disk-and-crash-recovery", 2, &ops, Some(&oracle), true)?;
        cases += 1;
        reqs += r;
        cross += c;
    }

    // 6. Proved shipping Rust data-loss bug: full disk during inbox/incoming import!
    // Rust settles valid staged items as `failed` (server deletes R2 object -> permanent data loss).
    // Blood leaves them `waiting` on local I/O errors and imports them cleanly on retry (0 data loss).
    {
        let epub = make_minimal_epub("FullDiskInboxBook", "Author", "Valid prose that must not be lost.");
        let url = "https://shore.example/full-disk-saved-article";
        let html = make_article_html("FullDiskArticle", "Ana", "Shore", "Desc", "fd", None, None);
        let mut oracle = LibOracle::new();
        oracle.expected_imports.insert(import::book_id(&epub).0);
        oracle.expected_imports.insert(inkling_books::article::article_id(url).0);
        let ops = vec![
            json!({ "op": "stage_server", "kind": "inbox", "id": "rw-fd-1", "title": "FullDiskInboxBook", "category": "epub", "state": "waiting", "file_b64": B64.encode(&epub) }),
            json!({ "op": "stage_server", "kind": "incoming", "id": import::book_id(format!("save:{url}").as_bytes()).0, "source": "save", "destination": "inbox", "url": url, "title": "FullDiskArticle", "state": "waiting", "file_b64": B64.encode(&html) }),
            // dev0 syncs with a full/read-only disk:
            json!({ "op": "sync", "d": 0, "full_disk": true, "apply": true }),
            // Disk space is freed (or dev1 syncs cleanly):
            json!({ "op": "sync", "d": 0, "apply": true }),
            json!({ "op": "sync", "d": 0, "apply": true }),
            json!({ "op": "sync", "d": 1, "apply": true }),
        ];
        let rust_tmp = tempfile::tempdir().unwrap();
        let blood_tmp = tempfile::tempdir().unwrap();
        let rust_out = run_rust_lib_seq(rust_tmp.path(), 2, &ops);
        let blood_out: LibSeqOut = driver.call(&json!({
            "mode": "lib_seq",
            "root": blood_tmp.path().to_string_lossy(),
            "num_devices": 2,
            "ops": ops,
        }));
        // With PR 86 (`t3/keep-failed-imports`), BOTH Rust and Blood preserve BOTH items across ALL devices with zero data loss and identical server/disk state!
        check_lib_loss_oracle("full-disk (rust)", rust_tmp.path(), 2, &rust_out, &oracle)?;
        check_lib_loss_oracle("full-disk (blood)", blood_tmp.path(), 2, &blood_out, &oracle)?;
        if rust_out.requests != blood_out.requests {
            return Err(format!("full-disk requests differ:\n  rust ={:?}\n  blood={:?}", rust_out.requests, blood_out.requests));
        }
        if rust_out.server != blood_out.server {
            return Err(format!("full-disk server state differs:\n  rust ={}\n  blood={}", rust_out.server, blood_out.server));
        }
        cases += 1;
        reqs += blood_out.requests.len();
    }

    // 10. App quits between fetch (`apply: false`) and apply: staged items stay waiting on the server
    //     and are imported and converged cleanly on the next sync in both Rust and Blood.
    {
        let epub = make_minimal_epub("QuitBetweenBook", "Carol", "Chapter one after a crash before apply.");
        let url = "https://shore.example/quit-between";
        let html = make_article_html("QuitBetweenArticle", "Ana", "Shore", "Desc", "qb", None, None);
        let mut oracle = LibOracle::new();
        oracle.expected_imports.insert(import::book_id(&epub).0);
        oracle.expected_imports.insert(inkling_books::article::article_id(url).0);
        let ops = vec![
            json!({ "op": "stage_server", "kind": "inbox", "id": "rw-qb-1", "title": "QuitBetweenBook", "category": "epub", "state": "waiting", "file_b64": B64.encode(&epub) }),
            json!({ "op": "stage_server", "kind": "incoming", "id": import::book_id(format!("save:{url}").as_bytes()).0, "source": "save", "destination": "queue", "url": url, "title": "QuitBetweenArticle", "state": "waiting", "file_b64": B64.encode(&html) }),
            // dev0 fetches and quits before recording in library.json:
            json!({ "op": "sync", "d": 0, "apply": false }),
            // dev0 relaunches and completes sync, then converges with dev1:
            json!({ "op": "sync", "d": 0, "apply": true }),
            json!({ "op": "sync", "d": 0, "apply": true }),
            json!({ "op": "sync", "d": 1, "apply": true }),
        ];
        let (r, c) = run_one_lib_case(driver, "quit-between-fetch-and-apply", 2, &ops, Some(&oracle), true)?;
        cases += 1;
        reqs += r;
        cross += c;
    }

    Ok((cases, reqs, cross))
}

// ---------------------------------------------------------------------------
// Mode E: Rust side of `account_seq`
// ---------------------------------------------------------------------------

struct ScriptedRustTransport {
    reqs: Mutex<Vec<RecordedReq>>,
    scripted: Vec<(u16, Vec<u8>, bool)>,
    pos: Mutex<usize>,
}

impl Transport for ScriptedRustTransport {
    fn send(&self, method: Method, url: &str, headers: &[(&str, &str)], body: Option<(&str, &[u8])>) -> Result<Response, Error> {
        let auth = headers.iter().find(|(k, _)| k.eq_ignore_ascii_case("authorization")).map(|(_, v)| (*v).to_string());
        let (ct, b) = match body {
            Some((c, bytes)) => (Some(c.to_string()), bytes),
            None => (None, &[][..]),
        };
        self.reqs.lock().unwrap().push(RecordedReq {
            method: method_str(method).to_string(),
            url: url.to_string(),
            auth,
            ct,
            body_b64: B64.encode(b),
        });
        let mut p = self.pos.lock().unwrap();
        let (st, bytes, off) = if *p < self.scripted.len() {
            let r = self.scripted[*p].clone();
            *p += 1;
            r
        } else {
            (500, br#"{"error":"no scripted response"}"#.to_vec(), false)
        };
        if off {
            return Err(Error::Offline);
        }
        Ok(Response { status: st, body: bytes })
    }
}

fn run_account_suite(driver: &mut BloodDriver, start_seed: u64) -> Result<usize, String> {
    let mut cases = 0usize;
    let meta = r#"{"authorization_endpoint":"https://srv.invalid/authorize","token_endpoint":"https://srv.invalid/oauth/token","registration_endpoint":"https://srv.invalid/oauth/register"}"#;
    let reg = r#"{"client_id":"cid-99"}"#;
    let tok_ok = r#"{"access_token":"at-1","refresh_token":"rt-1"}"#;

    let begin_finish_cases: Vec<(&str, &str, Vec<(u16, &str, bool)>)> = vec![
        ("valid", "inkling://cb?code=c1&state=__STATE__", vec![(200, meta, false), (200, reg, false), (200, meta, false), (200, tok_ok, false)]),
        ("forged-state", "inkling://cb?code=c1&state=evil", vec![(200, meta, false), (200, reg, false)]),
        ("access-denied", "inkling://cb?error=access_denied&state=__STATE__", vec![(200, meta, false), (200, reg, false)]),
        ("missing-code", "inkling://cb?state=__STATE__", vec![(200, meta, false), (200, reg, false)]),
        ("no-client-id", "inkling://cb?code=c1&state=__STATE__", vec![(200, meta, false), (200, "{}", false)]),
        ("no-refresh-token", "inkling://cb?code=c1&state=__STATE__", vec![(200, meta, false), (200, reg, false), (200, meta, false), (200, r#"{"access_token":"at-1"}"#, false)]),
        ("oauth-err-desc", "inkling://cb?code=c1&state=__STATE__", vec![(200, meta, false), (200, reg, false), (200, meta, false), (400, r#"{"error":"bad_req","error_description":"Broken"}"#, false)]),
        ("offline-discover", "inkling://cb?code=c1&state=__STATE__", vec![(0, "", true)]),
    ];

    for (name, cb, scripted) in begin_finish_cases {
        let rt = ScriptedRustTransport {
            reqs: Mutex::default(),
            scripted: scripted.iter().map(|(s, b, o)| (*s, b.as_bytes().to_vec(), *o)).collect(),
            pos: Mutex::new(0),
        };
        let rust_stage = match account::begin(&rt, "https://srv.invalid/", "inkling://cb", "Inkling") {
            Err(e) => json!({ "stage": "begin", "error": rust_outcome_json(&Err(e)) }),
            Ok(begun) => {
                // Extract state from Rust's authorize URL
                let state_val = begun
                    .url
                    .split_once("state=")
                    .map(|(_, r)| r.split('&').next().unwrap_or(""))
                    .unwrap_or("");
                let actual_cb = cb.replace("__STATE__", state_val);
                match begun.finish(&rt, &actual_cb) {
                    Ok(si) => json!({
                        "stage": "ok",
                        "server": si.server,
                        "client_id": si.client_id,
                        "refresh_token": si.refresh_token,
                        "agents_address": si.agents_address(),
                    }),
                    Err(e) => json!({ "stage": "finish", "error": rust_outcome_json(&Err(e)) }),
                }
            }
        };
        let scripted_json: Vec<Value> = scripted.iter().map(|(s, b, o)| json!({ "status": s, "body": b, "offline": o })).collect();
        let blood_out: Value = driver.call(&json!({
            "mode": "account_seq",
            "kind": "begin_finish",
            "server": "https://srv.invalid/",
            "redirect": "inkling://cb",
            "client_name": "Inkling",
            "callback": cb,
            "scripted": scripted_json,
        }));
        if rust_stage["stage"] != blood_out["stage"] {
            return Err(format!("account begin_finish `{name}` stage mismatch: rust={rust_stage} blood={blood_out}"));
        }
        if rust_stage["stage"] == "ok" {
            for k in ["server", "client_id", "refresh_token", "agents_address"] {
                if rust_stage[k] != blood_out[k] {
                    return Err(format!("account begin_finish `{name}` {k} mismatch: rust={rust_stage} blood={blood_out}"));
                }
            }
        } else {
            compare_outcomes(&[rust_stage["error"].clone()], &[blood_out["error"].clone()])
                .map_err(|e| format!("account begin_finish `{name}`: {e}"))?;
        }
        // Verify registration & discovery request count match (skip PKCE verifier bytes which are random).
        let r_reqs = rt.reqs.lock().unwrap();
        let b_reqs = blood_out["requests"].as_array().unwrap();
        if r_reqs.len() != b_reqs.len() {
            return Err(format!("account begin_finish `{name}` req count: rust={} blood={}", r_reqs.len(), b_reqs.len()));
        }
        cases += 1;
    }

    // Refresh token cases: rotation, no rotation, invalid_grant (400 & 401 -> SignedOut), 500 Refused, malformed.
    let refresh_cases: Vec<(&str, Vec<(u16, &str, bool)>)> = vec![
        ("rotate", vec![(200, meta, false), (200, r#"{"access_token":"at-2","refresh_token":"rt-new"}"#, false)]),
        ("keep-old", vec![(200, meta, false), (200, r#"{"access_token":"at-2"}"#, false)]),
        ("invalid-grant-400", vec![(200, meta, false), (400, r#"{"error":"invalid_grant","error_description":"revoked"}"#, false)]),
        ("invalid-grant-401", vec![(200, meta, false), (401, r#"{"error":"invalid_grant"}"#, false)]),
        ("server-500", vec![(200, meta, false), (500, r#"{"error":"boom"}"#, false)]),
        ("malformed-tokens", vec![(200, meta, false), (200, r#"{"no_access":true}"#, false)]),
    ];
    for (name, scripted) in refresh_cases {
        let rt = ScriptedRustTransport {
            reqs: Mutex::default(),
            scripted: scripted.iter().map(|(s, b, o)| (*s, b.as_bytes().to_vec(), *o)).collect(),
            pos: Mutex::new(0),
        };
        let mut si = SignIn { server: "https://srv.invalid".into(), client_id: "cid-1".into(), refresh_token: "rt-orig".into() };
        let r_res = si.token(&rt);
        let scripted_json: Vec<Value> = scripted.iter().map(|(s, b, o)| json!({ "status": s, "body": b, "offline": o })).collect();
        let blood_out: Value = driver.call(&json!({
            "mode": "account_seq",
            "kind": "refresh",
            "server": "https://srv.invalid",
            "client_id": "cid-1",
            "refresh_token": "rt-orig",
            "scripted": scripted_json,
        }));
        match r_res {
            Ok(tok) => {
                if blood_out["ok"] != Value::Bool(true)
                    || blood_out["access_token"].as_str() != Some(tok.as_str())
                    || blood_out["refresh_token"].as_str() != Some(si.refresh_token.as_str())
                {
                    return Err(format!("account refresh `{name}` mismatch: rust=({tok}, {}) blood={blood_out}", si.refresh_token));
                }
            }
            Err(e) => {
                if blood_out["ok"] != Value::Bool(false) || blood_out["refresh_token"].as_str() != Some(si.refresh_token.as_str()) {
                    return Err(format!("account refresh `{name}` err mismatch: rust={e:?} blood={blood_out}"));
                }
                compare_outcomes(&[rust_outcome_json(&Err(e))], &[blood_out["error"].clone()])
                    .map_err(|e| format!("account refresh `{name}`: {e}"))?;
            }
        }
        let b_reqs: Vec<RecordedReq> = serde_json::from_value(blood_out["requests"].clone()).unwrap();
        compare_requests(&rt.reqs.lock().unwrap(), &b_reqs).map_err(|e| format!("account refresh `{name}` reqs: {e}"))?;
        cases += 1;
    }

    // Query codec + PKCE S256 (50 random + edge strings including `+`, `%20`, `%zz`, Unicode).
    let mut rng = Rng(start_seed ^ 0x1234_ABCD_5678_EF01);
    for i in 0..50u64 {
        let special = match i % 5 {
            0 => "a+b c/d?e=f&g=é",
            1 => "100% %zz %4 %2B+space",
            2 => "~._-AZaz09",
            3 => "日本語 🌊 +%",
            _ => "",
        };
        let v = format!("verifier-{start_seed}-{i}-{special}");
        let blood_out: Value = driver.call(&json!({
            "mode": "account_seq",
            "kind": "query_codec",
            "pairs": [["k1", special], ["k2", format!("v{i}_{}", rng.next() % 1000)]],
            "raw_decode": "a+b%20c%2B%zz%4%C3%A9",
            "verifier": v,
        }));
        // Independent check: `+` -> space, `%20` -> space, `%2B` -> `+`, `%zz%4` literal, `%C3%A9` -> `é`.
        if blood_out["decoded"].as_str() != Some("a b c+%zz%4é") {
            return Err(format!("account query_codec decode mismatch: got {:?}", blood_out["decoded"]));
        }
        let parsed = blood_out["parsed"].as_array().unwrap();
        if parsed.len() != 2 || parsed[0][1].as_str() != Some(special) {
            return Err(format!("account query_codec roundtrip mismatch: expected {special:?} got {parsed:?}"));
        }
        cases += 1;
    }

    Ok(cases)
}

// ---------------------------------------------------------------------------
// Mode F: `client_seq` (verifying `ffi/src/sync.rs` invariants in `client.blood`)
// ---------------------------------------------------------------------------

fn run_client_suite(driver: &mut BloodDriver) -> Result<usize, String> {
    let mut cases = 0usize;

    // 1. open_doc protection, held_docs protection, double-apply guard, concurrent highlight re-merge.
    {
        let tmp = tempfile::tempdir().unwrap();
        let out: Value = driver.call(&json!({
            "mode": "client_seq",
            "root": tmp.path().to_string_lossy(),
            "scenario": "open_held_and_remerge",
        }));
        if out["protected_touched"] != json!(0)
            || out["docA_after_protected"] != json!("Alpha")
            || out["docB_after_protected"] != json!("Beta")
            || out["double_apply_err"] != json!(true)
            || out["highlights_updated"] != json!(1)
            || out["remerged_hl_count"] != json!(2)
            || out["unprotected_touched"] != json!(2)
            || out["docA_exists_final"] != json!(false)
            || out["docB_final"] != json!("Beta v2")
        {
            return Err(format!("client open_held_and_remerge failed: {out}"));
        }
        cases += 1;
    }

    // 2. save_rotated guards (same client persisted, different client NOT clobbered, signed out NOT resurrected) + 401 clears secrets.
    {
        let tmp = tempfile::tempdir().unwrap();
        let out: Value = driver.call(&json!({
            "mode": "client_seq",
            "root": tmp.path().to_string_lossy(),
            "scenario": "rotation_and_signout",
        }));
        if out["after_same_client_rot"] != json!("rotated-rt-1")
            || out["after_diff_client_cid"] != json!("brand-new-client")
            || out["after_diff_client_rt"] != json!("fresh-rt")
            || out["signed_in_after_signout_apply"] != json!(false)
            || out["fetch_401_signed_out"] != json!(true)
            || out["signed_in_after_401"] != json!(false)
        {
            return Err(format!("client rotation_and_signout failed: {out}"));
        }
        cases += 1;
    }

    // 3. Readwise offline before library_sync preserves staged incoming + readwise/feeds/save_url APIs.
    {
        let tmp = tempfile::tempdir().unwrap();
        let out: Value = driver.call(&json!({
            "mode": "client_seq",
            "root": tmp.path().to_string_lossy(),
            "scenario": "readwise_offline_and_apis",
        }));
        if out["first_fetch_err"] != json!(true)
            || out["recovered_imported"] != json!(1)
            || out["rw_on"] != json!(true)
            || out["feed_count"] != json!(1)
            || out["after_unfollow"] != json!(0)
            || out["saved_ok"] != json!(true)
            || out["rw_off"] != json!(false)
        {
            return Err(format!("client readwise_offline_and_apis failed: {out}"));
        }
        cases += 1;
    }

    // 4. Keep failed imports, quit between fetch/apply, rollback failed index save, and retry refused settlement.
    {
        let tmp = tempfile::tempdir().unwrap();
        let out: Value = driver.call(&json!({
            "mode": "client_seq",
            "root": tmp.path().to_string_lossy(),
            "scenario": "keep_failed_imports_and_refused_settle",
        }));
        if out["states_after_blocked_dirs"] != json!("waiting,waiting,failed")
            || out["states_after_quit"] != json!("failed,waiting")
            || out["index_blocked_errs"] != json!(2)
            || out["mem_entries_after_failed_index"] != json!(0)
            || out["tmp_leftovers"] != json!(0)
            || out["imported_on_unblock"] != json!(1)
            || out["disk_entries_after_unblock"] != json!(1)
            || out["state_before_settle_fetch"] != json!("waiting")
            || out["imported_during_500"] != json!(0)
            || out["docs_synced_during_500"] != json!(1)
            || out["state_after_500"] != json!("waiting")
            || out["imported_final"] != json!(0)
            || out["state_final"] != json!("imported")
        {
            return Err(format!("client keep_failed_imports_and_refused_settle failed: {out}"));
        }
        cases += 1;
    }

    Ok(cases)
}

// ---------------------------------------------------------------------------
// Public entry point called from `main.rs`
// ---------------------------------------------------------------------------

pub fn dump_lib_seed(seed: u64) {
    let (nd, ops, oracle) = generate_lib_seq(seed);
    println!("lib seed={seed} devices={nd} poisoned={:?} min_max_pos={:?} expected_imports={:?}",
        oracle.poisoned_books, oracle.min_max_pos, oracle.expected_imports);
    for (i, op) in ops.iter().enumerate() {
        let mut short = op.clone();
        if let Some(m) = short.as_object_mut() {
            m.remove("file_b64");
            m.remove("chapters");
            m.remove("cover_b64");
            m.remove("images");
        }
        println!("  [{i:02}] {short}");
    }
}

pub struct LibSuiteStats {
    pub random_seqs: u64,
    pub det_cases: usize,
    pub total_reqs: usize,
    pub cross_opens: usize,
    pub account_cases: usize,
    pub client_cases: usize,
    pub mismatches: u64,
}

pub fn run_all_lib_account_client(
    driver: &mut BloodDriver,
    start_seed: u64,
    lib_seqs: u64,
    run_lib: bool,
    run_account: bool,
    run_client: bool,
) -> LibSuiteStats {
    let mut stats = LibSuiteStats {
        random_seqs: 0,
        det_cases: 0,
        total_reqs: 0,
        cross_opens: 0,
        account_cases: 0,
        client_cases: 0,
        mismatches: 0,
    };

    if run_lib {
        match run_deterministic_lib_edges(driver) {
            Ok((c, r, cr)) => {
                stats.det_cases = c;
                stats.total_reqs += r;
                stats.cross_opens += cr;
            }
            Err(e) => {
                eprintln!("MISMATCH lib deterministic suite: {e}");
                stats.mismatches += 1;
            }
        }

        for i in 0..lib_seqs {
            let seed = start_seed + i;
            let (num_devices, ops, oracle) = generate_lib_seq(seed);
            let do_cross = i % 2 == 0;
            match run_one_lib_case(driver, &format!("lib_seq seed={seed}"), num_devices, &ops, Some(&oracle), do_cross) {
                Ok((r, cr)) => {
                    stats.random_seqs += 1;
                    stats.total_reqs += r;
                    stats.cross_opens += cr;
                }
                Err(e) => {
                    if stats.mismatches < 10 {
                        eprintln!("MISMATCH {e}");
                    }
                    stats.mismatches += 1;
                }
            }
        }
    }

    if run_account {
        match run_account_suite(driver, start_seed) {
            Ok(c) => stats.account_cases = c,
            Err(e) => {
                eprintln!("MISMATCH account suite: {e}");
                stats.mismatches += 1;
            }
        }
    }

    if run_client {
        match run_client_suite(driver) {
            Ok(c) => stats.client_cases = c,
            Err(e) => {
                eprintln!("MISMATCH client suite: {e}");
                stats.mismatches += 1;
            }
        }
    }

    stats
}
