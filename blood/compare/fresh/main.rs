//! A device with the shipping app, by its own Rust: `shipping seed DATA FROM TO FILE...` fills a library
//! and `shipping sync DATA SERVER KIND` syncs it, as SyncClient in ffi/src/sync.rs does.
use inkling_books::highlights::Highlight;
use inkling_books::library::{Library, prepare, prepare_article};
use inkling_books::{BookId, Position};
use inkling_core::{Documents, Paths};
use inkling_sync::{self as sync, Disk, Net, SignIn};
use std::path::Path;
use std::time::{Duration, UNIX_EPOCH};

struct PageDisk<'a>(&'a Documents);
impl Disk for PageDisk<'_> {
    fn read(&self, id: &str) -> Option<String> {
        self.0.read(id).ok()
    }
    fn write(&mut self, id: &str, text: &str, saved_at: u64) -> Result<(), String> {
        self.0.restore(id, text, UNIX_EPOCH + Duration::from_millis(saved_at)).map_err(|e| e.to_string())
    }
    fn remove(&mut self, id: &str) -> Result<(), String> {
        self.0.remove(id).map_err(|e| e.to_string())
    }
    fn open_to_sync(&self, _: &str) -> bool {
        true
    }
}

/// A passage in every third item, a place in every second, and one passage taken away again.
fn read(lib: &mut Library, id: &BookId, n: usize) {
    let book = lib.load(id).unwrap();
    let chapter = book.chapters.len() / 2;
    if n % 2 == 0 {
        lib.set_position(id, Position { chapter, fraction: 0.4 }).unwrap();
    }
    let text = &book.chapters[chapter].text;
    let words = |from: usize| -> Highlight {
        let line = text[from..].find(|c: char| c.is_ascii_lowercase()).map_or(from, |at| from + at);
        let end = line + text[line..].find(['\n', '.', '*', '[', '<']).unwrap_or(text.len() - line);
        Highlight { chapter, start: line, end, words: text[line..end].into(), made: 1_700_000_000_000 + n as u64 }
    };
    if n % 3 == 0 {
        lib.edit_highlights(id, vec![words(0)], &[]).unwrap();
        if n % 9 == 0 {
            let gone = words(0);
            lib.edit_highlights(id, vec![], std::slice::from_ref(&gone)).unwrap();
        }
    }
}

fn seed(data: &Path, from: usize, to: usize, files: &[String]) {
    let dir = data.join("library");
    let mut lib = Library::open(&dir).unwrap();
    for n in from..to {
        let mut body = String::new();
        for p in 0..(8 + n % 30) {
            body += &format!("<p>Paragraph {p} of piece {n}: the tide came in slowly over the flats, and the birds lifted as it reached them.</p>");
        }
        let html = format!("<html><head><title>Piece {n}</title></head><body><article><h1>Piece {n}</h1>{body}<img src='/{n}.jpg' alt='The river'>{body}</article></body></html>");
        let picture = std::env::var("PICTURE").unwrap();
        let mut fetch = |_: &str| std::fs::read(&picture).ok();
        let made = prepare_article(&dir, &format!("https://reading.example/{n}"), &html, &mut fetch).unwrap();
        lib.add(&made).unwrap();
        read(&mut lib, &made.id, n);
    }
    for (n, file) in files.iter().enumerate() {
        let made = prepare(&dir, Path::new(file)).unwrap_or_else(|e| panic!("{file}: {e}"));
        lib.add(&made).unwrap();
        read(&mut lib, &made.id, n);
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    assert!(args[1].starts_with("/private/tmp/"));
    if args[0] == "seed" {
        return seed(Path::new(&args[1]), args[2].parse().unwrap(), args[3].parse().unwrap(), &args[4..]);
    }
    assert!(args[2].starts_with("http://127.0.0.1:"));
    let paths = Paths { dir: args[1].clone().into() };
    let mut state = sync::load_state(&paths, &args[3]);
    let mut sign_in = SignIn { server: args[2].clone(), client_id: "test".into(), refresh_token: "test".into() };
    let synced = sync::run(&Net::new(), &mut sign_in, &state, &paths, &[]).unwrap_or_else(|e| panic!("{e}"));
    let store = Documents::new(&paths);
    sync::documents::apply(synced.documents, &mut state, &mut PageDisk(&store));
    sync::save_state(&paths, &state).unwrap();
    assert!(synced.library.problems.is_empty(), "{:?}", synced.library.problems);
    let mut lib = Library::open(paths.dir.join("library")).unwrap();
    for entry in synced.library.books {
        lib.record(entry).unwrap();
    }
    for (id, position, chapters, at) in synced.library.positions {
        lib.take_position(&id, position, chapters, at).unwrap();
    }
    for (id, incoming) in synced.library.highlights {
        lib.join_highlights(&id, incoming).unwrap();
    }
}
