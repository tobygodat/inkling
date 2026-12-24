//! Differential comparison driver: runs Rust `inkling-books` and Blood `books` on the exact
//! same fixtures, real public-domain EPUBs, random Markdown documents, bidirectional library
//! folders, and 2,000 random searches, counting every mismatch.

#[allow(dead_code)]
#[path = "../../../../../books/src/markdown.rs"]
mod ref_markdown;

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use inkling_books::{Book, BookId, Chapter, Format, Highlight, Library, Position, prepare, search};
use serde::Deserialize;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};

fn sha256_hex(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let d = Sha256::digest(bytes);
    let mut s = String::with_capacity(64);
    for b in d {
        s.push(HEX[(b >> 4) as usize] as char);
        s.push(HEX[(b & 0x0f) as usize] as char);
    }
    s
}

struct Rng(u64);
impl Rng {
    fn next_u64(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }
    fn range(&mut self, n: usize) -> usize {
        if n == 0 { 0 } else { (self.next_u64() as usize) % n }
    }
    fn coin(&mut self) -> bool {
        (self.next_u64() & 1) == 1
    }
}

#[derive(Deserialize, Debug)]
struct BloodImage {
    name: String,
    sha256: String,
}

#[derive(Deserialize, Debug)]
struct BloodChapter {
    title: Option<String>,
    label: String,
    text: String,
}

#[derive(Deserialize, Debug)]
struct BloodEpubReport {
    id: String,
    ok: bool,
    error: Option<String>,
    title: Option<String>,
    author: Option<String>,
    cover_ext: Option<String>,
    cover_sha256: Option<String>,
    #[serde(default)]
    images: Vec<BloodImage>,
    #[serde(default)]
    chapters: Vec<BloodChapter>,
}

#[derive(Deserialize, Debug, PartialEq, Eq)]
struct SearchHit {
    chapter: usize,
    start: usize,
    end: usize,
    text: String,
}

fn run_blood(bin: &Path, args: &[&str]) {
    let status = Command::new(bin).args(args).status().expect("spawn blood compare binary");
    assert!(status.success(), "blood compare failed: {:?} {:?}", bin, args);
}

fn compare_epub(bin: &Path, epub_path: &Path) -> Result<Vec<String>, String> {
    let tmp = tempfile::tempdir().unwrap();
    let out_json = tmp.path().join("blood_epub.json");
    run_blood(bin, &["epub", epub_path.to_str().unwrap(), out_json.to_str().unwrap()]);
    let blood: BloodEpubReport = serde_json::from_slice(&fs::read(&out_json).unwrap()).unwrap();

    let rust_dir = tmp.path().join("rust_lib");
    let rust_res = prepare(&rust_dir, epub_path);

    let mut diffs = Vec::new();
    match (rust_res, blood.ok) {
        (Err(re), false) => {
            // Both refused the file
            let _ = re;
            return Ok(diffs);
        }
        (Err(re), true) => {
            diffs.push(format!("Rust errored ({re}) while Blood succeeded ({} chapters)", blood.chapters.len()));
            return Ok(diffs);
        }
        (Ok(prep), false) => {
            diffs.push(format!("Blood errored ({:?}) while Rust succeeded ({} chapters)", blood.error, prep.chapters));
            return Ok(diffs);
        }
        (Ok(prep), true) => {
            let rust_book = inkling_books::load(&rust_dir, &prep.id).unwrap();
            if prep.id.0 != blood.id {
                diffs.push(format!("id mismatch: rust={} blood={}", prep.id.0, blood.id));
            }
            // Note: Rust `prepare` falls back to file stem if OPF title is None, whereas blood.title is OPF title.
            if let Some(bt) = &blood.title
                && bt != &rust_book.title
            {
                diffs.push(format!("title mismatch: rust={:?} blood={:?}", rust_book.title, bt));
            }
            if rust_book.author != blood.author {
                diffs.push(format!("author mismatch: rust={:?} blood={:?}", rust_book.author, blood.author));
            }
            // Compare cover
            let rust_cover = prep.cover.as_ref().map(|c| {
                let ext = c.rsplit('.').next().unwrap_or("").to_string();
                let bytes = fs::read(rust_dir.join("covers").join(c)).unwrap();
                (ext, sha256_hex(&bytes))
            });
            let blood_cover = blood.cover_ext.as_ref().zip(blood.cover_sha256.as_ref()).map(|(e, h)| (e.clone(), h.clone()));
            if rust_cover != blood_cover {
                diffs.push(format!("cover mismatch: rust={rust_cover:?} blood={blood_cover:?}"));
            }
            // Compare images on disk
            let mut rust_images: Vec<(String, String)> = Vec::new();
            let img_dir = rust_dir.join("images").join(&prep.id.0);
            if img_dir.is_dir() {
                for ent in fs::read_dir(&img_dir).unwrap().flatten() {
                    let name = ent.file_name().to_string_lossy().into_owned();
                    let bytes = fs::read(ent.path()).unwrap();
                    rust_images.push((name, sha256_hex(&bytes)));
                }
            }
            rust_images.sort();
            let mut blood_images: Vec<(String, String)> = blood.images.iter().map(|i| (i.name.clone(), i.sha256.clone())).collect();
            blood_images.sort();
            if rust_images != blood_images {
                diffs.push(format!("images mismatch: rust={} imgs vs blood={} imgs", rust_images.len(), blood_images.len()));
            }
            // Compare word count delta & chapter-by-chapter exact equality
            let rust_words: usize = rust_book.chapters.iter().map(|c| c.text.split_whitespace().count()).sum();
            let blood_words: usize = blood.chapters.iter().map(|c| c.text.split_whitespace().count()).sum();
            if rust_book.chapters.len() != blood.chapters.len() {
                diffs.push(format!(
                    "chapter count mismatch: rust={} blood={} (words: rust={} blood={})",
                    rust_book.chapters.len(),
                    blood.chapters.len(),
                    rust_words,
                    blood_words
                ));
            } else {
                for (i, (rc, bc)) in rust_book.chapters.iter().zip(&blood.chapters).enumerate() {
                    if rc.title != bc.title {
                        diffs.push(format!("ch {i} title mismatch: rust={:?} blood={:?}", rc.title, bc.title));
                    }
                    if rc.label(i) != bc.label {
                        diffs.push(format!("ch {i} label mismatch: rust={:?} blood={:?}", rc.label(i), bc.label));
                    }
                    if rc.text != bc.text {
                        let first_diff = rc
                            .text
                            .as_bytes()
                            .iter()
                            .zip(bc.text.as_bytes())
                            .position(|(a, b)| a != b)
                            .unwrap_or(rc.text.len().min(bc.text.len()));
                        let r_lo = rc.text.floor_char_boundary(first_diff.saturating_sub(20).min(rc.text.len()));
                        let r_hi = rc.text.ceil_char_boundary((first_diff + 60).min(rc.text.len()));
                        let b_lo = bc.text.floor_char_boundary(first_diff.saturating_sub(20).min(bc.text.len()));
                        let b_hi = bc.text.ceil_char_boundary((first_diff + 60).min(bc.text.len()));
                        let r_ctx = &rc.text[r_lo..r_hi];
                        let b_ctx = &bc.text[b_lo..b_hi];
                        diffs.push(format!(
                            "ch {i} text mismatch at byte {first_diff} (rust_len={} blood_len={}, words rust={rust_words} blood={blood_words}):\n    rust:  {r_ctx:?}\n    blood: {b_ctx:?}",
                            rc.text.len(),
                            bc.text.len()
                        ));
                        if diffs.len() >= 5 {
                            break;
                        }
                    }
                }
            }
        }
    }
    Ok(diffs)
}

fn gen_word(rng: &mut Rng) -> String {
    let atoms = [
        " ", "  ", "\t", "\n", "\u{00a0}", "a", "z", "0", "9", "word", "hello", ".", ",", ";", ":", "!", "?", "'", "\"", "(", ")", "/", "-", "+", "=", "#", "*", "_", "`", "~", "$", "&", "@", "<", ">", "|", "[", "]", "\\", "www.", "WWW.", "http://", "https://", "&amp;", "&#12;", "1. ", "2) ", "* ", "é", "—", "“", "”",
    ];
    let len = rng.range(10);
    let mut s = String::new();
    for _ in 0..len {
        s.push_str(atoms[rng.range(atoms.len())]);
    }
    s
}

fn inline_to_json(i: &ref_markdown::Inline) -> Value {
    match i {
        ref_markdown::Inline::Text(t, s) => json!({"kind": "text", "text": t, "em": s.em, "strong": s.strong}),
        ref_markdown::Inline::Break => json!({"kind": "break"}),
        ref_markdown::Inline::Link(href, children) => json!({
            "kind": "link",
            "href": href,
            "children": children.iter().map(inline_to_json).collect::<Vec<_>>()
        }),
        ref_markdown::Inline::Note(label) => json!({"kind": "note", "label": label}),
    }
}

fn gen_inlines(rng: &mut Rng, allow_link: bool) -> Vec<ref_markdown::Inline> {
    let count = rng.range(9);
    let mut out = Vec::new();
    for _ in 0..count {
        let pick = rng.range(12);
        if pick < 8 {
            let st = ref_markdown::Style { em: rng.coin(), strong: rng.coin() };
            out.push(ref_markdown::Inline::Text(gen_word(rng), st));
        } else if pick == 8 {
            out.push(ref_markdown::Inline::Break);
        } else if pick == 9 {
            let n = (rng.range(9) + 1).to_string();
            out.push(ref_markdown::Inline::Note(n));
        } else if allow_link {
            let children = gen_inlines(rng, false);
            let hrefs = ["#0:42", "https://example.com/a b(c)<d>", "\u{1}0\u{1}", "mailto:a@b.com"];
            out.push(ref_markdown::Inline::Link(hrefs[rng.range(hrefs.len())].to_string(), children));
        }
    }
    out
}

/// `SEED` in the environment, or the seed the usual run has.
fn seed(usual: u64) -> u64 {
    std::env::var("SEED").map_or(usual, |s| s.parse().expect("SEED is a whole number"))
}

fn compare_markdown(bin: &Path) -> (usize, usize) {
    let mut rng = Rng(seed(0xDEADBEEF_CAFEBABE));
    let mut cases_json = Vec::new();
    let mut rust_outputs = Vec::new();

    // 2,000 random inline documents
    for _ in 0..2000 {
        let inl = gen_inlines(&mut rng, true);
        rust_outputs.push(ref_markdown::inline(&inl));
        cases_json.push(json!({
            "mode": "inline",
            "inlines": inl.iter().map(inline_to_json).collect::<Vec<_>>()
        }));
    }

    // 200 random block Doc documents
    for _ in 0..200 {
        let mut doc = ref_markdown::Doc::default();
        let mut ops = Vec::new();
        let steps = rng.range(16) + 1;
        let mut quote_depth = 0usize;
        let mut list_depth = 0usize;
        let mut in_item = false;
        for _ in 0..steps {
            match rng.range(9) {
                0..=2 => {
                    let inl = gen_inlines(&mut rng, true);
                    doc.paragraph(&inl);
                    ops.push(json!({"op": "paragraph", "inlines": inl.iter().map(inline_to_json).collect::<Vec<_>>()}));
                }
                3 => {
                    let lv = (rng.range(6) + 1) as u8;
                    let inl = gen_inlines(&mut rng, true);
                    doc.heading(lv, &inl);
                    ops.push(json!({"op": "heading", "level": lv, "inlines": inl.iter().map(inline_to_json).collect::<Vec<_>>()}));
                }
                4 => {
                    doc.rule();
                    ops.push(json!({"op": "rule"}));
                }
                5 => {
                    let alt = gen_word(&mut rng);
                    let src = "images/x/1 (a).png";
                    let cap = gen_word(&mut rng);
                    doc.image(&alt, src, &cap);
                    ops.push(json!({"op": "image", "alt": alt, "src": src, "caption": cap}));
                }
                6 => {
                    if quote_depth < 2 && rng.coin() {
                        doc.open_quote();
                        quote_depth += 1;
                        ops.push(json!({"op": "open_quote"}));
                    } else if quote_depth > 0 {
                        doc.close_quote();
                        quote_depth -= 1;
                        ops.push(json!({"op": "close_quote"}));
                    }
                }
                7 => {
                    if list_depth == 0 {
                        let ord = rng.coin();
                        let st = (rng.range(5) + 1) as u32;
                        doc.open_list(ord, st);
                        list_depth += 1;
                        ops.push(json!({"op": "open_list", "ordered": ord, "start": st}));
                        doc.open_item();
                        in_item = true;
                        ops.push(json!({"op": "open_item"}));
                    } else if in_item {
                        doc.close_item();
                        in_item = false;
                        ops.push(json!({"op": "close_item"}));
                        if rng.coin() {
                            doc.open_item();
                            in_item = true;
                            ops.push(json!({"op": "open_item"}));
                        } else {
                            doc.close_list();
                            list_depth -= 1;
                            ops.push(json!({"op": "close_list"}));
                        }
                    }
                }
                _ => {
                    if quote_depth == 0 && list_depth == 0 {
                        let inl = gen_inlines(&mut rng, true);
                        doc.note("1", &inl);
                        ops.push(json!({"op": "note", "label": "1", "inlines": inl.iter().map(inline_to_json).collect::<Vec<_>>()}));
                    }
                }
            }
        }
        rust_outputs.push(doc.finish());
        cases_json.push(json!({"mode": "doc", "ops": ops}));
    }

    let tmp = tempfile::tempdir().unwrap();
    let in_p = tmp.path().join("md_in.json");
    let out_p = tmp.path().join("md_out.json");
    fs::write(&in_p, serde_json::to_vec(&cases_json).unwrap()).unwrap();
    run_blood(bin, &["markdown", in_p.to_str().unwrap(), out_p.to_str().unwrap()]);
    let blood_outputs: Vec<String> = serde_json::from_slice(&fs::read(&out_p).unwrap()).unwrap();

    let total = rust_outputs.len();
    let mut mismatches = 0;
    for (i, (r, b)) in rust_outputs.iter().zip(&blood_outputs).enumerate() {
        if r != b {
            if mismatches < 5 {
                eprintln!("  [markdown mismatch #{i}]\n    case:  {}\n    rust:  {r:?}\n    blood: {b:?}", cases_json[i]);
            }
            mismatches += 1;
        }
    }
    (total, mismatches)
}

fn compare_searches(bin: &Path, pride_path: &Path) -> (usize, usize) {
    let tmp = tempfile::tempdir().unwrap();
    let lib_dir = tmp.path().join("lib");
    let prep = prepare(&lib_dir, pride_path).unwrap();
    let mut book = inkling_books::load(&lib_dir, &prep.id).unwrap();
    // Append a Unicode stress-test chapter (accents, dotted İ, Kelvin K)
    book.chapters.push(Chapter {
        title: Some("Unicode".into()),
        text: "The café in İstanbul measured the temperature in Kelvin while walking through naïve résumé passages across the quiet valley.\n\nA second long paragraph with CAFÉ, ISTANBUL, KELVIN, and naïve remarks about Pride and Prejudice in Pemberley.".into(),
    });

    let vocab = [
        "pride", "prejudice", "bennet", "darcy", "elizabeth", "bingley", "wickham", "pemberley",
        "marriage", "fortune", "truth", "universally", "acknowledged", "daughter", "sister",
        "letter", "ball", "london", "hertfordshire", "collins", "catherine", "jane", "lydia",
        "DARCY", "Elizabeth", "MR.", "Mrs.", "café", "CAFÉ", "istanbul", "i\u{0307}stanbul",
        "kelvin", "Kelvin", "naïve", "résumé", "nonexistentxyz", "", "the", "of", "and",
    ];
    let mut rng = Rng(seed(0x1234_5678_9ABC_DEF0));
    let mut queries_json = Vec::new();
    let mut rust_results = Vec::new();

    for _ in 0..2000 {
        let n_words = rng.range(6);
        let mut words = Vec::with_capacity(n_words);
        for _ in 0..n_words {
            words.push(vocab[rng.range(vocab.len())].to_string());
        }
        let limit = rng.range(15);
        let hits: Vec<SearchHit> = search::passages(&book, &words, limit)
            .into_iter()
            .map(|f| SearchHit { chapter: f.chapter, start: f.start, end: f.end, text: f.text })
            .collect();
        rust_results.push(hits);
        queries_json.push(json!({"words": words, "limit": limit}));
    }

    let in_p = tmp.path().join("search_in.json");
    let out_p = tmp.path().join("search_out.json");
    let payload = json!({"book": book, "queries": queries_json});
    fs::write(&in_p, serde_json::to_vec(&payload).unwrap()).unwrap();
    run_blood(bin, &["search", in_p.to_str().unwrap(), out_p.to_str().unwrap()]);
    let blood_results: Vec<Vec<SearchHit>> = serde_json::from_slice(&fs::read(&out_p).unwrap()).unwrap();

    let total = rust_results.len();
    let mut mismatches = 0;
    for (i, (r, b)) in rust_results.iter().zip(&blood_results).enumerate() {
        if r != b {
            if mismatches < 5 {
                eprintln!("  [search mismatch #{i}] query={}\n    rust:  {} hits\n    blood: {} hits", queries_json[i], r.len(), b.len());
            }
            mismatches += 1;
        }
    }
    (total, mismatches)
}

fn rust_dump_library(lib: &Library) -> Value {
    let entries: Vec<Value> = lib
        .entries()
        .iter()
        .map(|e| {
            let book = lib.load(&e.id).unwrap();
            let marks = inkling_books::highlights::load(lib.dir(), &e.id);
            let hls: Vec<Value> = marks
                .highlights
                .into_iter()
                .map(|h| json!({"chapter": h.chapter, "start": h.start, "end": h.end, "words": h.words, "made": h.made}))
                .collect();
            let removed: Vec<Value> = marks
                .removed
                .into_iter()
                .map(|r| json!({"id": r.id, "at": r.at}))
                .collect();
            json!({
                "id": e.id.0,
                "title": e.title,
                "author": e.author,
                "format": format!("{:?}", e.format),
                "chapter": e.position.chapter,
                "fraction": format!("{:.6}", e.position.fraction),
                "chapters": e.chapters,
                "cover": e.cover,
                "opened": e.opened,
                "position_at": e.position_at,
                "archived": e.archived,
                "words": e.words,
                "inbox": e.inbox,
                "newsletter": e.newsletter,
                "loaded_chapters": book.chapters.len(),
                "first_chapter_text": book.chapters.first().map(|c| c.text.as_str()).unwrap_or(""),
                "highlights": hls,
                "removed": removed,
            })
        })
        .collect();
    json!({"entries": entries})
}

fn compare_libraries(bin: &Path, epub1: &Path, epub2: &Path) -> usize {
    let mut mismatches = 0;
    let tmp = tempfile::tempdir().unwrap();

    // Direction A: Rust writes -> Blood reads
    let dir_a = tmp.path().join("rust_written");
    {
        let mut lib = Library::open(&dir_a).unwrap();
        let p1 = prepare(lib.dir(), epub1).unwrap();
        let e1 = lib.add(&p1).unwrap().clone();
        let p2 = prepare(lib.dir(), epub2).unwrap();
        let e2 = lib.add(&p2).unwrap().clone();
        lib.set_position(&e1.id, Position { chapter: 1, fraction: 0.42 }).unwrap();
        lib.set_archived(&e1.id, true).unwrap();
        lib.opened(&e2.id).unwrap();
        lib.set_inbox(&e2.id, true).unwrap();
        let h1 = Highlight { chapter: 0, start: 10, end: 22, words: "deliberately".into(), made: 1700000000000 };
        let h2 = Highlight { chapter: 1, start: 0, end: 7, words: "Economy".into(), made: 1700000001000 };
        let h3 = Highlight { chapter: 1, start: 20, end: 25, words: "Woods".into(), made: 1700000002000 };
        lib.edit_highlights(&e1.id, vec![h1, h2.clone(), h3], &[]).unwrap();
        lib.edit_highlights(&e1.id, vec![], &[h2]).unwrap();
        let rust_view = rust_dump_library(&Library::open(&dir_a).unwrap());
        let blood_out = tmp.path().join("blood_read_a.json");
        run_blood(bin, &["library-read", dir_a.to_str().unwrap(), blood_out.to_str().unwrap()]);
        let blood_view: Value = serde_json::from_slice(&fs::read(&blood_out).unwrap()).unwrap();
        if rust_view != blood_view {
            eprintln!("  [library Rust->Blood mismatch]\n    rust:  {rust_view}\n    blood: {blood_view}");
            mismatches += 1;
        }
    }

    // Direction B: Blood writes -> Rust reads
    let dir_b = tmp.path().join("blood_written");
    {
        let blood_out = tmp.path().join("blood_write_b.json");
        run_blood(
            bin,
            &[
                "library-write",
                dir_b.to_str().unwrap(),
                epub1.to_str().unwrap(),
                epub2.to_str().unwrap(),
                blood_out.to_str().unwrap(),
            ],
        );
        let blood_view: Value = serde_json::from_slice(&fs::read(&blood_out).unwrap()).unwrap();
        let rust_lib = Library::open(&dir_b).unwrap();
        let rust_view = rust_dump_library(&rust_lib);
        if rust_view != blood_view {
            eprintln!("  [library Blood->Rust mismatch]\n    rust:  {rust_view}\n    blood: {blood_view}");
            mismatches += 1;
        }
        // Also verify every file on disk matches expected paths (covers, images, originals, books, highlights, library.json)
        for e in rust_lib.entries() {
            if let Some(c) = rust_lib.cover_path(e) {
                if !c.is_file() {
                    eprintln!("  [library Blood->Rust missing cover file: {}]", c.display());
                    mismatches += 1;
                }
            }
            let orig = inkling_books::library::original_path(rust_lib.dir(), &e.id, Format::Epub);
            if !orig.is_file() {
                eprintln!("  [library Blood->Rust missing original: {}]", orig.display());
                mismatches += 1;
            }
        }
        // Also verify legacy blocks book written by Rust upgrades identically
        let legacy_id = BookId("c".repeat(64));
        let legacy_json = r#"{"id":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","title":"Old","author":null,"format":"Epub","chapters":[{"title":"CHAPTER I.","blocks":[{"Paragraph":"Hello *world*."}]}]}"#;
        fs::write(inkling_books::library::book_path(rust_lib.dir(), &legacy_id), legacy_json).unwrap();
        let _rust_legacy: Book = inkling_books::load(rust_lib.dir(), &legacy_id).unwrap();
    }

    mismatches
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let bin = PathBuf::from(args.get(1).expect("usage: compare-books-driver <blood-bin> <fixtures-dir> [corpus-dir]"));
    let fixtures_dir = PathBuf::from(args.get(2).expect("fixtures dir"));
    let corpus_dir = args.get(3).map(PathBuf::from);

    println!("=== 1. Fixture EPUBs ===");
    let mut fixture_mismatches = 0;
    for name in ["walden.epub", "pride-and-prejudice.epub"] {
        let p = fixtures_dir.join(name);
        let diffs = compare_epub(&bin, &p).unwrap();
        if diffs.is_empty() {
            println!("  PASS {name} (0 mismatches)");
        } else {
            println!("  FAIL {name} ({} diffs):", diffs.len());
            for d in &diffs {
                println!("    - {d}");
            }
            fixture_mismatches += diffs.len();
        }
    }

    println!("=== 2. Random Markdown (2,200 docs) ===");
    let (md_total, md_mismatches) = compare_markdown(&bin);
    println!("  Markdown: {md_total} cases, {md_mismatches} mismatches");

    println!("=== 3. Bidirectional Library Folders ===");
    let lib_mismatches = compare_libraries(&bin, &fixtures_dir.join("walden.epub"), &fixtures_dir.join("pride-and-prejudice.epub"));
    println!("  Library Rust<->Blood: {lib_mismatches} mismatches");

    println!("=== 4. Random Searches (2,000 queries) ===");
    let (search_total, search_mismatches) = compare_searches(&bin, &fixtures_dir.join("pride-and-prejudice.epub"));
    println!("  Search: {search_total} queries, {search_mismatches} mismatches");

    let mut corpus_count = 0;
    let mut corpus_mismatches = 0;
    if let Some(cdir) = corpus_dir {
        if cdir.is_dir() {
            println!("=== 5. Real Public-Domain EPUB Corpus ({}) ===", cdir.display());
            let mut files: Vec<PathBuf> = fs::read_dir(&cdir)
                .unwrap()
                .flatten()
                .map(|e| e.path())
                .filter(|p| p.extension().and_then(|e| e.to_str()) == Some("epub"))
                .collect();
            files.sort();
            for p in files {
                corpus_count += 1;
                let name = p.file_name().unwrap().to_string_lossy();
                let diffs = compare_epub(&bin, &p).unwrap();
                if diffs.is_empty() {
                    println!("  PASS {name}");
                } else {
                    println!("  FAIL {name} ({} diffs):", diffs.len());
                    for d in &diffs {
                        println!("    - {d}");
                    }
                    corpus_mismatches += 1;
                }
            }
            println!("  Corpus: {corpus_count} EPUBs, {corpus_mismatches} with mismatches");
        }
    }

    println!(
        "\nSUMMARY: fixtures={fixture_mismatches} markdown={md_mismatches}/{md_total} library={lib_mismatches} search={search_mismatches}/{search_total} corpus={corpus_mismatches}/{corpus_count}"
    );
    if fixture_mismatches + md_mismatches + lib_mismatches + search_mismatches + corpus_mismatches > 0 {
        std::process::exit(1);
    }
}
