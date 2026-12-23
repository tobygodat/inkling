//! Minimal Rust importer worker for memory benchmarking, hostile-file testing, and fuzzing.
//! Supports single-shot CLI mode (for exact per-process peak RSS via wait4/time -l)
//! and persistent JSONL stdin/stdout mode (for fast 20k+ mutation fuzzing).
//!
//! Single-shot usage:
//!   rust_worker <parse-epub|parse-pdf|parse-article|prepare|article> <path> [dir_or_url]
//! JSONL mode (no args):
//!   Reads JSON lines: {"op":"parse_epub"|"parse_pdf"|"parse_article"|"prepare"|"article", ...}

use std::fs;
use std::io::{self, BufRead, Write};
use std::path::Path;

use inkling_books::{Chapter, ImportError, Library, article, import, prepare, prepare_article};
use serde_json::{Value, json};

/// Writes the chapters' titles and text to the file `out` names, if the request names one.
fn dump(out: &str, chapters: &[Chapter]) {
    if out.is_empty() {
        return;
    }
    let mut text = String::new();
    for c in chapters {
        text.push_str(c.title.as_deref().unwrap_or(""));
        text.push_str("\n\u{1f}\n");
        text.push_str(&c.text);
        text.push_str("\n\u{1e}\n");
    }
    fs::write(out, text).expect("write the chapters");
}

fn run_one(op: &str, path: &str, extra: &str, dump_to: &str) -> Value {
    match op {
        "parse_epub" | "parse_pdf" | "parse_file" => {
            let bytes = match fs::read(path) {
                Ok(b) => b,
                Err(e) => return json!({"ok": false, "error": e.to_string()}),
            };
            match import::parse(Path::new(path), &bytes) {
                Ok(p) => {
                    dump(dump_to, &p.book.chapters);
                    json!({"ok": true, "chapters": p.book.chapters.len(), "images": p.images.len()})
                }
                Err(ImportError::Scanned) => json!({"ok": false, "kind": "NoText", "error": "Scanned"}),
                Err(e) => json!({"ok": false, "kind": "Unreadable", "error": e.to_string()}),
            }
        }
        "parse_article" => {
            let bytes = match fs::read(path) {
                Ok(b) => b,
                Err(e) => return json!({"ok": false, "error": e.to_string()}),
            };
            let html = String::from_utf8_lossy(&bytes);
            let url = if extra.is_empty() { "https://example.com/article" } else { extra };
            match article::parse(url, &html, &mut |_| None) {
                Ok(p) => {
                    dump(dump_to, &p.book.chapters);
                    json!({"ok": true, "chapters": p.book.chapters.len(), "title": p.book.title})
                }
                Err(e) => json!({"ok": false, "error": e.to_string()}),
            }
        }
        "prepare" => {
            let dir = Path::new(extra);
            let mut lib = match Library::open(dir) {
                Ok(l) => l,
                Err(e) => return json!({"ok": false, "error": e.to_string()}),
            };
            match prepare(dir, Path::new(path)) {
                Ok(prep) => match lib.add(&prep) {
                    Ok(entry) => json!({"ok": true, "id": entry.id.0, "chapters": entry.chapters, "words": entry.words}),
                    Err(e) => json!({"ok": false, "error": e.to_string()}),
                },
                Err(e) => json!({"ok": false, "error": e.to_string()}),
            }
        }
        "article" => {
            let dir = Path::new(extra);
            let html = match fs::read_to_string(path) {
                Ok(s) => s,
                Err(e) => return json!({"ok": false, "error": e.to_string()}),
            };
            let mut lib = match Library::open(dir) {
                Ok(l) => l,
                Err(e) => return json!({"ok": false, "error": e.to_string()}),
            };
            match prepare_article(dir, "https://example.com/article", &html, &mut |_| None) {
                Ok(prep) => match lib.add(&prep) {
                    Ok(entry) => json!({"ok": true, "id": entry.id.0, "chapters": entry.chapters, "words": entry.words}),
                    Err(e) => json!({"ok": false, "error": e.to_string()}),
                },
                Err(e) => json!({"ok": false, "error": e.to_string()}),
            }
        }
        _ => json!({"ok": false, "error": format!("unknown op: {op}")}),
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() >= 3 {
        let op = &args[1];
        let path = &args[2];
        let extra = args.get(3).map(String::as_str).unwrap_or("");
        let out = run_one(op, path, extra, "");
        println!("{out}");
        return;
    }
    let stdin = io::stdin();
    let stdout = io::stdout();
    let mut out = io::BufWriter::new(stdout.lock());
    for line in stdin.lock().lines() {
        let Ok(line) = line else { break };
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        let val: Value = match serde_json::from_str(line) {
            Ok(v) => v,
            Err(e) => {
                let _ = writeln!(out, "{}", json!({"ok": false, "error": e.to_string()}));
                let _ = out.flush();
                continue;
            }
        };
        let op = val.get("op").and_then(Value::as_str).unwrap_or("");
        let path = val
            .get("file_path")
            .or_else(|| val.get("html_path"))
            .and_then(Value::as_str)
            .unwrap_or("");
        let extra = val
            .get("dir")
            .or_else(|| val.get("url"))
            .and_then(Value::as_str)
            .unwrap_or("");
        let dump_to = val.get("out").and_then(Value::as_str).unwrap_or("");
        let res = run_one(op, path, extra, dump_to);
        let _ = writeln!(out, "{res}");
        let _ = out.flush();
    }
}
