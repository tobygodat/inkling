//! The books, articles, reading positions, highlights and incoming items in step with the server.
//!
//! A book's id is the hash of its file (or canonical URL for an article) and books are only added,
//! so books never conflict: each device sends up what the server lacks and brings down what it
//! lacks. A position carries when it moved, and the later one wins in both directions, so it
//! follows the device read last. It is sent as a place in the chapters the server has, which may
//! be those of an older parse. Incoming raw HTML pages (saved URLs, feed items and newsletters)
//! are parsed here with `inkling-books` (`prepare_article`, TOB-534) so there is only one parser.
//!
//! [`sync`] runs off the UI thread. It stores the parsed files and covers it brings down (they
//! are named by their hash, so writing them is safe from any thread) and leaves the index,
//! `library.json`, and highlights files to the app, which records [`Outcome`] on the UI thread.

use crate::api::{Api, Body};
use crate::transport::MAX_FILE_BYTES;
use crate::{Error, Method};
use inkling_books::import::ImportError;
use inkling_books::library::{book_path, write_atomic};
use inkling_books::{Book, BookId, Entry, Format, Highlight, Library, Position, Prepared, highlights, import};
use serde::Deserialize;
use serde_json::json;
use std::collections::BTreeMap;
use std::path::Path;
use std::{fs, io};

mod artwork;

#[derive(Deserialize)]
struct Listing {
    books: Vec<Row>,
    #[serde(default)]
    inbox: Vec<InboxItem>,
    #[serde(default)]
    incoming: Vec<IncomingItem>,
}

#[derive(Deserialize)]
struct Row {
    id: String,
    title: String,
    author: Option<String>,
    format: Format,
    chapters: usize,
    cover: Option<String>,
    added: u64,
    #[serde(default)]
    chapter: usize,
    #[serde(default)]
    fraction: f32,
    #[serde(default)]
    position_at: u64,
    #[serde(default)]
    inbox: bool,
}

#[derive(Deserialize)]
struct InboxItem {
    readwise_id: String,
    category: String,
    state: String,
}

#[derive(Deserialize)]
struct IncomingItem {
    id: String,
    destination: String,
    url: String,
    #[serde(default)]
    title: Option<String>,
    #[serde(default)]
    author: Option<String>,
    #[serde(default)]
    site: Option<String>,
    state: String,
}

#[derive(Deserialize)]
struct HighlightsListing {
    highlights: Vec<ServerHighlight>,
}

#[derive(Deserialize)]
struct ServerHighlight {
    book_id: String,
    chapter: usize,
    start: usize,
    end: usize,
    words: String,
    made: u64,
}

/// What the app records in its library on the UI thread.
#[derive(Debug, Default, PartialEq)]
pub struct Outcome {
    /// Books another device added. Their parsed files and covers are already stored.
    pub books: Vec<Entry>,
    /// Places read on another device after this one, how many chapters the server's copy has, and when.
    pub positions: Vec<(BookId, Position, usize, u64)>,
    /// Readwise uploads, saved URLs, feed items and newsletters, parsed and stored.
    pub imported: Vec<Prepared>,
    /// What to tell the server about `imported`, through [`settle`], once the index has them.
    pub settled: Vec<Settled>,
    /// Missing artwork found for existing articles. Never count it as a new import.
    pub artwork: Vec<Prepared>,
    /// Merged highlights to save for books that received highlights from another device.
    pub highlights: Vec<(BookId, Vec<Highlight>)>,
    /// Books that couldn't go up or come down, with why. The rest carry on.
    pub problems: Vec<String>,
}

/// A staged item whose book this device has. The server deletes its only copy when it is told, so
/// it is told once `library.json` lists the book, never before.
#[derive(Clone, Debug, PartialEq)]
pub struct Settled {
    path: String,
    book: BookId,
}

impl Outcome {
    /// Leaves out items imported again only because the server still lists them.
    pub(crate) fn without(&mut self, recorded: &[Settled]) {
        let mut again = self.settled.iter().map(|item| recorded.contains(item));
        self.imported.retain(|_| !again.next().unwrap_or(false));
        self.settled.retain(|item| !recorded.contains(item));
    }
}

/// Tells the server which staged items are safely in this device's library. Told twice, it changes
/// nothing; never told, the item waits and is imported again. Returns those it refused, to tell it
/// again: one refusal mustn't hold up the rest of the sync.
pub fn settle(api: &Api, settled: &[Settled]) -> Result<Vec<Settled>, Error> {
    let mut refused = vec![];
    for item in settled {
        match api.send(Method::Post, &item.path, Body::Json(json!({ "state": "imported", "book_id": item.book.0 }))) {
            Ok(_) => {}
            Err(Error::Refused { .. }) => refused.push(item.clone()),
            Err(stop) => return Err(stop),
        }
    }
    Ok(refused)
}

/// Brings the library in `dir` and the server into step. A book that can't move is a problem
/// and the rest go on; being offline or signed out stops it.
pub fn sync(api: &Api, dir: &Path) -> Result<Outcome, Error> {
    let listing: Listing = api.json(Method::Get, "/v1/library", Body::None)?;
    let entries = Library::open(dir).map_err(|e| Error::Local(format!("The library couldn't be read ({e}).")))?.entries().to_vec();
    let mut out = Outcome::default();

    let mut on_server: Vec<String> = listing.books.iter().map(|b| b.id.clone()).collect();

    // A large pre-artwork library mustn't hold up reading positions or highlights.
    let mut repairs = 4;
    // Oldest first, so the server lists them in the order they were added.
    for entry in entries.iter().rev() {
        let there = listing.books.iter().find(|b| b.id == entry.id.0);
        let sent = match there {
            None => upload(api, dir, entry, &mut out.problems),
            Some(b) if b.cover.is_none() && entry.cover.is_some() => send_cover(api, dir, entry).and_then(|()| send_row(api, dir, entry, None)),
            Some(_) => Ok(()),
        };
        match sent {
            Ok(()) => {
                if there.is_none() {
                    on_server.push(entry.id.0.clone());
                }
            }
            Err(Error::Refused { message, .. } | Error::Local(message)) => {
                out.problems.push(format!("{} didn't go up: {message}", entry.title));
                continue;
            }
            Err(stop) => return Err(stop),
        }
        if there.is_some() && entry.format == Format::Article && repairs > 0 {
            artwork::repair(api, dir, entry, &mut repairs, &mut out);
        }
        match there {
            Some(b) if b.position_at > entry.position_at => {
                out.positions.push((entry.id.clone(), Position { chapter: b.chapter, fraction: b.fraction }, b.chapters, b.position_at));
            }
            _ if entry.position_at > there.map_or(0, |b| b.position_at) => {
                let place = entry.position_among(there.map_or(entry.chapters, |b| b.chapters));
                let position = json!({ "chapter": place.chapter, "fraction": place.fraction, "at": entry.position_at });
                api.send(Method::Put, &format!("/v1/books/{}/position", entry.id.0), Body::Json(position))?;
            }
            _ => {}
        }
    }

    for row in listing.books.iter().filter(|b| !entries.iter().any(|e| e.id.0 == b.id)) {
        match download(api, dir, row, &mut out.problems) {
            Ok(entry) => out.books.push(entry),
            Err(Error::Refused { message, .. } | Error::Local(message)) => out.problems.push(format!("{} didn't come down: {message}", row.title)),
            // The app records the books that did come, so the next pass goes on from here.
            Err(Error::Offline) if !out.books.is_empty() => {
                out.problems.push(format!("Sync stopped before {}: {}", row.title, Error::Offline));
                return Ok(out);
            }
            Err(stop) => return Err(stop),
        }
    }

    // Sync highlights before settling any inbox or incoming items, and only for books already on
    // the server so Readwise always has the book's title, author and source URL.
    sync_highlights(api, dir, &entries, &out.books, &on_server, &mut out.highlights)?;

    for item in listing.inbox.iter().filter(|i| i.state == "waiting") {
        let path = format!("/v1/inbox/{}", item.readwise_id);
        if !take(api, path, "Readwise upload", &mut out, |bytes| import_upload(dir, item, bytes))? {
            return Ok(out);
        }
    }
    for item in listing.incoming.iter().filter(|i| i.state == "waiting") {
        let path = format!("/v1/incoming/{}", item.id);
        if !take(api, path, item.title.as_deref().unwrap_or(&item.url), &mut out, |bytes| import_incoming(api, dir, item, bytes))? {
            return Ok(out);
        }
    }

    Ok(out)
}

/// Imports one staged item, and says whether to go on to the next. An item that can't be read is
/// settled as failed; one this device couldn't store stays on the server for the next sync. A
/// network error after an import ends the pass early, so the app still records what it brought.
fn take(
    api: &Api,
    path: String,
    name: &str,
    out: &mut Outcome,
    import: impl FnOnce(&[u8]) -> Result<Prepared, ImportError>,
) -> Result<bool, Error> {
    let bytes = match api.send(Method::Get, &format!("{path}/file"), Body::None) {
        Ok(bytes) => bytes,
        // Another device took it first.
        Err(Error::Refused { status: 404, .. }) => return Ok(true),
        Err(e) if !out.imported.is_empty() => {
            out.problems.push(format!("Sync stopped before {name}: {e}"));
            return Ok(false);
        }
        Err(e) => return Err(e),
    };
    match import(&bytes) {
        Ok(prepared) => {
            out.settled.push(Settled { path, book: prepared.id.clone() });
            out.imported.push(prepared);
        }
        Err(ImportError::Unreadable(why)) => out.problems.push(format!("{name} couldn't be stored, so it waits on the server: {why}")),
        Err(bad) => match api.send(Method::Post, &path, Body::Json(json!({ "state": "failed", "error": bad.to_string() }))) {
            Ok(_) => {}
            Err(e) if !out.imported.is_empty() => {
                out.problems.push(format!("Sync stopped at {name}: {e}"));
                return Ok(false);
            }
            Err(e) => return Err(e),
        },
    }
    Ok(true)
}

/// Parses a Readwise upload into the library's folder, as Add would.
fn import_upload(dir: &Path, item: &InboxItem, bytes: &[u8]) -> Result<Prepared, ImportError> {
    let unreadable = |e: io::Error| ImportError::Unreadable(e.to_string());
    let extension = if item.category == "pdf" { "pdf" } else { "epub" };
    let incoming = dir.join("incoming");
    fs::create_dir_all(&incoming).map_err(unreadable)?;
    let file = incoming.join(format!("{}.{extension}", import::book_id(bytes).0));
    write_atomic(&file, bytes).map_err(unreadable)?;
    let prepared = inkling_books::prepare(dir, &file);
    let _ = fs::remove_file(&file);
    prepared
}

/// Parses a staged HTML article (from `/save`, a feed, or a newsletter) with `inkling-books`.
fn import_incoming(api: &Api, dir: &Path, item: &IncomingItem, bytes: &[u8]) -> Result<Prepared, ImportError> {
    let html = String::from_utf8_lossy(bytes);
    let transport = api.transport();
    let mut fetch_picture = |url: &str| {
        if !url.starts_with("https://") && !url.starts_with("http://") {
            return None;
        }
        let response = transport.send(Method::Get, url, &[], None).ok()?;
        (200..300).contains(&response.status).then_some(response.body)
    };
    let mut prepared = inkling_books::prepare_article(dir, &item.url, &html, &mut fetch_picture)?;
    if prepared.author.is_none() {
        prepared.author = item.author.clone();
    }
    if prepared.site.is_none() {
        prepared.site = item.site.clone();
    }
    if prepared.title.is_empty()
        && let Some(title) = &item.title
    {
        prepared.title = title.clone();
    }
    prepared.inbox = item.destination == "inbox";
    Ok(prepared)
}

// Matches HighlightsBatch in server/src/highlights.ts. Readwise export is a separate step.
pub(crate) const MAX_HIGHLIGHTS_PER_POST: usize = 500;

fn highlight_key(h: &Highlight) -> (usize, usize, usize, &str) {
    (h.chapter, h.start, h.end, h.words.as_str())
}

/// Syncs highlights in both directions for every book on this device. Uploading pushes unsent
/// highlights to Readwise on the server when connected.
fn sync_highlights(
    api: &Api,
    dir: &Path,
    local_entries: &[Entry],
    downloaded: &[Entry],
    on_server: &[String],
    out: &mut Vec<(BookId, Vec<Highlight>)>,
) -> Result<(), Error> {
    let listed: HighlightsListing = match api.json(Method::Get, "/v1/highlights", Body::None) {
        Ok(listed) => listed,
        // Older server without highlights sync: leave local highlights untouched.
        Err(Error::Refused { status: 404, .. }) => return Ok(()),
        Err(e) => return Err(e),
    };
    let mut remote_by_book: BTreeMap<String, Vec<Highlight>> = BTreeMap::new();
    for h in listed.highlights {
        remote_by_book.entry(h.book_id).or_default().push(Highlight {
            chapter: h.chapter,
            start: h.start,
            end: h.end,
            words: h.words,
            made: h.made,
        });
    }

    for entry in local_entries.iter().chain(downloaded.iter()) {
        let local = highlights::load(dir, &entry.id);
        let remote = remote_by_book.get(&entry.id.0).map(Vec::as_slice).unwrap_or(&[]);

        if on_server.iter().any(|id| id == &entry.id.0) {
            let mut missing = local.iter().filter(|h| !remote.iter().any(|r| highlight_key(r) == highlight_key(h)));
            loop {
                let batch: Vec<_> = missing.by_ref().take(MAX_HIGHLIGHTS_PER_POST).collect();
                if batch.is_empty() {
                    break;
                }
                api.send(Method::Post, &format!("/v1/books/{}/highlights", entry.id.0), Body::Json(json!({ "highlights": batch })))?;
            }
        }

        let mut merged = local;
        let before = merged.len();
        for r in remote {
            if !merged.iter().any(|h| highlight_key(h) == highlight_key(r)) {
                merged.push(r.clone());
            }
        }
        if merged.len() > before {
            merged.sort_by_key(|h| (h.chapter, h.start, h.made));
            out.push((entry.id.clone(), merged));
        }
    }
    Ok(())
}

/// The parsed file, every chapter, its images, the cover, then the row: the server refuses the
/// row until the file and chapters are there, so a sync cut short leaves no half book in an
/// agent's list.
fn upload(api: &Api, dir: &Path, entry: &Entry, problems: &mut Vec<String>) -> Result<(), Error> {
    let bytes = fs::read(book_path(dir, &entry.id)).map_err(|e| Error::Local(format!("its file couldn't be read ({e})")))?;
    if bytes.len() > MAX_FILE_BYTES {
        return Err(Error::Local("it is larger than the 25 MB the server keeps".into()));
    }
    let book: Book = serde_json::from_slice(&bytes).map_err(|e| Error::Local(format!("its file couldn't be read ({e})")))?;
    api.send(Method::Put, &format!("/v1/books/{}/file", entry.id.0), Body::Bytes(&bytes))?;
    for (at, chapter) in book.chapters.iter().enumerate() {
        let title = chapter.title.clone().unwrap_or_else(|| format!("Chapter {}", at + 1));
        let body = json!({ "title": title, "text": chapter.text });
        api.send(Method::Put, &format!("/v1/books/{}/chapters/{at}", entry.id.0), Body::Json(body))?;
    }
    for name in images(&book) {
        let Ok(bytes) = fs::read(dir.join(import::image_dir(&entry.id)).join(&name)) else { continue };
        api.send(Method::Put, &format!("/v1/books/{}/images/{name}", entry.id.0), Body::Bytes(&bytes))?;
    }
    if entry.format == Format::Article
        && let Err(error) = artwork::upload(api, dir, entry)
    {
        problems.push(format!("Couldn't send artwork for {}: {error}", entry.title));
    }
    send_cover(api, dir, entry)?;
    send_row(api, dir, entry, book.source.as_ref().map(|s| s.url.as_str()))
}

fn send_cover(api: &Api, dir: &Path, entry: &Entry) -> Result<(), Error> {
    let Some(name) = &entry.cover else { return Ok(()) };
    let bytes = fs::read(dir.join("covers").join(name)).map_err(|e| Error::Local(format!("its cover couldn't be read ({e})")))?;
    api.send(Method::Put, &format!("/v1/covers/{name}"), Body::Bytes(&bytes)).map(drop)
}

fn send_row(api: &Api, dir: &Path, entry: &Entry, source_url: Option<&str>) -> Result<(), Error> {
    let loaded_url;
    let source_url = match source_url {
        Some(url) => Some(url),
        None => {
            loaded_url = inkling_books::load(dir, &entry.id).ok().and_then(|b| b.source.map(|s| s.url));
            loaded_url.as_deref()
        }
    };
    let row = json!({
        "title": entry.title,
        "author": entry.author,
        "format": entry.format,
        "chapters": entry.chapters,
        "cover": entry.cover,
        "added": entry.added,
        "source_url": source_url,
        "inbox": entry.inbox,
    });
    api.send(Method::Put, &format!("/v1/books/{}", entry.id.0), Body::Json(row)).map(drop)
}

/// Stores a book another device added: its parsed file, checked to be one, and its cover.
fn download(api: &Api, dir: &Path, row: &Row, problems: &mut Vec<String>) -> Result<Entry, Error> {
    let id = BookId(row.id.clone());
    let bytes = api.send(Method::Get, &format!("/v1/books/{}/file", row.id), Body::None)?;
    let book: Book = serde_json::from_slice(&bytes).map_err(|e| Error::Local(format!("its file couldn't be read ({e})")))?;
    if book.id != id {
        return Err(Error::Local("its file is another book".into()));
    }
    let folder = dir.join(import::image_dir(&id));
    for name in images(&book) {
        match api.send(Method::Get, &format!("/v1/books/{}/images/{name}", row.id), Body::None) {
            Ok(image) => fs::create_dir_all(&folder).and_then(|()| write_atomic(&folder.join(&name), &image)).map_err(|e| Error::Local(e.to_string()))?,
            // A picture the other device couldn't send shows as its alt text.
            Err(Error::Refused { status: 404, .. }) => {}
            Err(e) => return Err(e),
        }
    }
    write_atomic(&book_path(dir, &id), &bytes).map_err(|e| Error::Local(e.to_string()))?;
    let cover = match &row.cover {
        Some(name) if !name.contains('/') && !name.starts_with('.') => {
            let image = api.send(Method::Get, &format!("/v1/covers/{name}"), Body::None)?;
            fs::create_dir_all(dir.join("covers")).and_then(|()| write_atomic(&dir.join("covers").join(name), &image)).ok().map(|()| name.clone())
        }
        _ => None,
    };
    let mut meta = Prepared::of(&book);
    if book.format == Format::Article
        && let Err(error) = artwork::download(api, dir, &mut meta)
    {
        problems.push(format!("Couldn't get artwork for {}: {error}", row.title));
    }
    Ok(Entry {
        id,
        title: row.title.clone(),
        author: row.author.clone(),
        format: row.format,
        position: Position { chapter: row.chapter, fraction: row.fraction },
        added: row.added,
        chapters: row.chapters,
        cover,
        opened: 0,
        position_at: row.position_at,
        archived: 0,
        site: meta.site,
        words: meta.words,
        excerpt: meta.excerpt,
        picture: meta.picture,
        icon: meta.icon,
        inbox: row.inbox,
        newsletter: meta.newsletter,
        moved: vec![],
    })
}

/// The file names of the pictures a book's chapters show, as `images/<id>/<n>.<ext>` links name them.
fn images(book: &Book) -> Vec<String> {
    let prefix = format!("{}/", import::image_dir(&book.id));
    let mut names: Vec<String> = book
        .chapters
        .iter()
        .flat_map(|c| c.text.match_indices(&prefix).map(|(at, _)| &c.text[at + prefix.len()..]))
        .filter_map(|rest| {
            let name: String = rest.chars().take_while(|c| c.is_ascii_alphanumeric() || *c == '.').collect();
            (name.contains('.') && !name.starts_with('.')).then_some(name)
        })
        .collect();
    names.sort();
    names.dedup();
    names
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Fake;
    use inkling_books::{Chapter, Moved};

    fn book(title: &str) -> Book {
        let id = import::book_id(title.as_bytes());
        let text = format!("{title}, page one.\n\n![The pond](images/{}/1.png \"In winter\")\n", id.0);
        Book { id, title: title.into(), author: None, format: Format::Epub, parser: inkling_books::book::PARSER, chapters: vec![Chapter { title: None, text }], source: None }
    }

    fn signed_api(fake: &dyn crate::Transport) -> Api<'_> {
        let begun = crate::account::begin(fake, crate::FAKE_SERVER, "inkling://callback", "test").unwrap();
        let token = begun.finish(fake, &crate::fake_way_back(&begun.url).unwrap()).unwrap().token(fake).unwrap();
        Api::new(fake, crate::FAKE_SERVER, token)
    }

    #[test]
    fn article_artwork_survives_sync_and_a_legacy_resave_without_replacing_text() {
        let fake = Fake::memory();
        let api = signed_api(&fake);
        let (mac, phone) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());
        let mut source = Library::open(mac.path()).unwrap();
        let mut reader = Library::open(phone.path()).unwrap();
        let url = "https://shore.example/waves";
        let html = format!(
            r#"<html><head><title>The waves</title><meta property="og:image" content="/lead.jpg">
            <link rel="icon" href="/shore.png"></head><body><article><p>{}</p></article></body></html>"#,
            "Waves rolled back out to sea. ".repeat(40)
        );
        let picture = b"\xff\xd8\xffimage";
        let icon = b"\x89PNG\r\n\x1a\nicon";
        let mut fetch = |url: &str| Some(if url.ends_with("jpg") { picture.to_vec() } else { icon.to_vec() });
        let saved = inkling_books::prepare_article(mac.path(), url, &html, &mut fetch).unwrap();
        source.add(&saved).unwrap();
        let original = source.load(&saved.id).unwrap();
        assert_eq!(sync(&api, mac.path()).unwrap(), Outcome::default());
        let entry = sync(&api, phone.path()).unwrap().books.pop().unwrap();
        assert_eq!(entry.picture, saved.picture);
        assert_eq!(entry.icon, saved.icon);
        assert_eq!(fs::read(reader.picture_path(&entry).unwrap()).unwrap(), picture);
        assert_eq!(fs::read(reader.icon_path(&entry).unwrap()).unwrap(), icon);
        reader.record(entry).unwrap();
        assert_eq!(reader.load(&saved.id).unwrap(), original);
        assert_eq!(sync(&api, phone.path()).unwrap(), Outcome::default());
        // The index and sync receipt can outlive a file that failed to
        // migrate to a replacement device.
        let icon_path = reader.icon_path(reader.entry(&saved.id).unwrap()).unwrap();
        fs::remove_file(&icon_path).unwrap();
        let recovered = sync(&api, phone.path()).unwrap();
        assert_eq!(fs::read(&icon_path).unwrap(), icon);
        assert_eq!(recovered.artwork.len(), 1);
        assert!(recovered.imported.is_empty());

        let restored = tempfile::tempdir().unwrap();
        let mut old_phone = Library::open(restored.path()).unwrap();
        old_phone.insert(&original).unwrap();
        let repair = sync(&api, restored.path()).unwrap();
        assert!(repair.imported.is_empty());
        assert_eq!(repair.artwork.len(), 1);
        old_phone.add(&repair.artwork[0]).unwrap();
        assert_eq!(old_phone.entry(&saved.id).unwrap().icon, saved.icon);
        assert_eq!(sync(&api, restored.path()).unwrap(), Outcome::default());

        let old = tempfile::tempdir().unwrap();
        let mut legacy = Library::open(old.path()).unwrap();
        legacy.insert(&original).unwrap();
        legacy.set_position(&saved.id, Position { chapter: 0, fraction: 0.37 }).unwrap();
        let again = inkling_books::prepare_article(old.path(), url, &html.replace("Waves", "Edited"), &mut fetch).unwrap();
        let row = legacy.add(&again).unwrap();
        assert_eq!((&row.picture, &row.icon), (&saved.picture, &saved.icon));
        assert_eq!(row.position.fraction, 0.37);
        assert_eq!(legacy.load(&saved.id).unwrap(), original);
    }

    #[test]
    fn a_book_crosses_once_and_the_place_read_last_wins_both_ways() {
        let fake = Fake::memory();
        let api = signed_api(&fake);
        let (mac, phone) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());
        let walden = book("Walden");

        let mut library = Library::open(mac.path()).unwrap();
        library.insert(&walden).unwrap();
        let pictures = mac.path().join(import::image_dir(&walden.id));
        fs::create_dir_all(&pictures).unwrap();
        fs::write(pictures.join("1.png"), b"png").unwrap();
        library.set_position(&walden.id, Position { chapter: 0, fraction: 0.25 }).unwrap();
        assert_eq!(sync(&api, mac.path()).unwrap(), Outcome::default());

        let came = sync(&api, phone.path()).unwrap();
        assert_eq!(came.books.len(), 1);
        assert_eq!(came.books[0].position, Position { chapter: 0, fraction: 0.25 });
        let mut on_phone = Library::open(phone.path()).unwrap();
        on_phone.record(came.books[0].clone()).unwrap();
        assert_eq!(on_phone.load(&walden.id).unwrap(), walden);
        assert_eq!(fs::read(phone.path().join(import::image_dir(&walden.id)).join("1.png")).unwrap(), b"png", "its pictures come with it");

        // Read further on the phone: the Mac takes that place, and doesn't send its older one back.
        let later = library.entry(&walden.id).unwrap().position_at + 10;
        on_phone.take_position(&walden.id, Position { chapter: 0, fraction: 0.75 }, 1, later).unwrap();
        assert_eq!(sync(&api, phone.path()).unwrap(), Outcome::default());
        let back = sync(&api, mac.path()).unwrap();
        assert_eq!(back.positions, vec![(walden.id.clone(), Position { chapter: 0, fraction: 0.75 }, 1, later)]);
        assert!(library.take_position(&walden.id, Position { chapter: 0, fraction: 0.75 }, 1, later).unwrap());
        assert!(!library.take_position(&walden.id, Position { chapter: 0, fraction: 0.1 }, 1, later).unwrap());
        assert_eq!(sync(&api, mac.path()).unwrap(), Outcome::default());
    }

    #[test]
    fn a_place_crosses_between_two_parses_of_a_book() {
        let fake = Fake::memory();
        let api = signed_api(&fake);
        let (mac, phone) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());
        let text = |n: usize| format!("Part {n} begins here, and goes on.\n");
        let chapter = |text: String| Chapter { title: None, text };
        let old = Book { chapters: (0..6).map(|n| chapter(text(n))).collect(), ..book("Parts") };
        let new = Book { chapters: vec![chapter([text(0), text(1), text(2), text(3)].join("\n")), chapter([text(4), text(5)].join("\n"))], ..old.clone() };

        let mut on_mac = Library::open(mac.path()).unwrap();
        on_mac.insert(&old).unwrap();
        on_mac.set_position(&old.id, Position { chapter: 4, fraction: 0.5 }).unwrap();
        sync(&api, mac.path()).unwrap();
        let mut on_phone = Library::open(phone.path()).unwrap();
        on_phone.record(sync(&api, phone.path()).unwrap().books[0].clone()).unwrap();

        // The Mac has the file, so it reads the book again. The phone keeps the text it was sent.
        let mut upgrade = Prepared::of(&new);
        upgrade.moved = Some(Moved::all(&old, &new));
        let mac_entry = on_mac.add(&upgrade).unwrap().clone();
        assert_eq!((mac_entry.chapters, mac_entry.position.chapter), (2, 1));
        assert!((mac_entry.position.fraction - 0.25).abs() < 0.02, "the middle of Part 4: {:?}", mac_entry.position);
        assert_eq!(sync(&api, phone.path()).unwrap(), Outcome::default(), "reading it again moves no other device");

        on_mac.set_position(&old.id, Position { chapter: 0, fraction: 0.875 }).unwrap();
        sync(&api, mac.path()).unwrap();
        let (id, place, chapters, at) = sync(&api, phone.path()).unwrap().positions.remove(0);
        assert!(on_phone.take_position(&id, place, chapters, at).unwrap());
        let phone_place = on_phone.entry(&id).unwrap().position;
        assert!(phone_place.chapter == 3 && (phone_place.fraction - 0.5).abs() < 0.03, "the middle of Part 3: {phone_place:?}");

        on_phone.set_position(&id, Position { chapter: 5, fraction: 0.5 }).unwrap();
        sync(&api, phone.path()).unwrap();
        let (id, place, chapters, at) = sync(&api, mac.path()).unwrap().positions.remove(0);
        assert!(on_mac.take_position(&id, place, chapters, at).unwrap());
        let mac_place = on_mac.entry(&id).unwrap().position;
        assert!(mac_place.chapter == 1 && (mac_place.fraction - 0.75).abs() < 0.02, "the middle of Part 5: {mac_place:?}");

        // Once the phone has the file too, each still sends the same places.
        assert_eq!(on_phone.add(&upgrade).unwrap().position, mac_place);
        assert_eq!(sync(&api, phone.path()).unwrap(), Outcome::default());
        assert_eq!(sync(&api, mac.path()).unwrap(), Outcome::default());
    }

    #[test]
    fn incoming_saves_feeds_newsletters_and_highlights_sync_across_devices() {
        let fake = Fake::memory();
        let api = signed_api(&fake);
        let (mac, phone) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());

        let words = "The tide came in slowly over the flats, and the birds lifted as it reached them. ".repeat(8);
        let article_html = format!(
            "<!doctype html><html><head><title>Notes on the tide</title><meta property=\"og:site_name\" content=\"The Shore\">\
             <meta name=\"author\" content=\"Ana Lima\"><meta name=\"description\" content=\"Flats at dawn.\"></head>\
             <body><article><h1>Notes on the tide</h1><p>{words}</p><p>{words}</p></article></body></html>"
        );
        let newsletter_html = format!(
            "<!doctype html><html><head><title>Sunday Dispatch</title><meta property=\"og:site_name\" content=\"Weekly Letters\">\
             <meta name=\"author\" content=\"Weekly Letters\"></head>\
             <body><article><h1>Sunday Dispatch</h1><p>{words}</p><p>{words}</p></article></body></html>"
        );

        fake.stage_incoming("save", "queue", "https://shore.example/tide", Some("Notes on the tide"), article_html.as_bytes());
        fake.stage_incoming("newsletter", "inbox", "https://tobygodat.com/newsletters/abc", Some("Sunday Dispatch"), newsletter_html.as_bytes());

        // Mac syncs first: parses both with inkling-books, settles incoming, and adds them locally.
        let mut mac_lib = Library::open(mac.path()).unwrap();
        let first = sync(&api, mac.path()).unwrap();
        assert_eq!(first.imported.len(), 2);
        for prepared in first.imported {
            mac_lib.add(&prepared).unwrap();
        }
        settle(&api, &first.settled).unwrap();
        let saved = mac_lib.entries().iter().find(|e| e.title == "Notes on the tide").unwrap().clone();
        let letter = mac_lib.entries().iter().find(|e| e.title == "Sunday Dispatch").unwrap().clone();
        assert_eq!((saved.format, saved.inbox, saved.newsletter, saved.site.as_deref()), (Format::Article, false, false, Some("The Shore")));
        assert_eq!((letter.format, letter.inbox, letter.newsletter, letter.site.as_deref()), (Format::Article, true, true, Some("Weekly Letters")));

        // Mac highlights a passage, then syncs up the parsed articles and highlight.
        let h_mac = Highlight { chapter: 0, start: 2, end: 19, words: "Notes on the tide".into(), made: 1_700_000_000_000 };
        mac_lib.set_highlights(&saved.id, std::slice::from_ref(&h_mac)).unwrap();
        assert_eq!(sync(&api, mac.path()).unwrap(), Outcome::default());

        // Phone syncs: downloads both articles without re-parsing and receives the highlight.
        let mut phone_lib = Library::open(phone.path()).unwrap();
        let on_phone = sync(&api, phone.path()).unwrap();
        assert!(on_phone.imported.is_empty(), "incoming items were already settled");
        assert_eq!(on_phone.books.len(), 2);
        for entry in on_phone.books {
            phone_lib.record(entry).unwrap();
        }
        for (id, hs) in on_phone.highlights {
            phone_lib.set_highlights(&id, &hs).unwrap();
        }
        let phone_saved = phone_lib.entry(&saved.id).unwrap();
        assert_eq!((phone_saved.inbox, phone_saved.site.as_deref(), phone_saved.excerpt.as_deref()), (false, Some("The Shore"), Some("Flats at dawn.")));
        assert!(phone_saved.words > 100);
        assert!(phone_lib.entry(&letter.id).unwrap().inbox, "newsletter stays in Inbox on the second device");
        assert!(phone_lib.entry(&letter.id).unwrap().newsletter, "and is still a newsletter there");
        assert_eq!(phone_lib.highlights(&saved.id), vec![h_mac.clone()]);

        // Phone adds a second highlight; Mac receives the merged list without duplicating h_mac.
        let h_phone = Highlight { chapter: 0, start: 25, end: 45, words: "The tide came in".into(), made: 1_700_000_005_000 };
        phone_lib.set_highlights(&saved.id, &[h_mac.clone(), h_phone.clone()]).unwrap();
        assert_eq!(sync(&api, phone.path()).unwrap(), Outcome::default());
        let back = sync(&api, mac.path()).unwrap();
        assert_eq!(back.highlights, vec![(saved.id.clone(), vec![h_mac, h_phone])]);
    }

    #[test]
    fn retry_sends_only_the_missing_highlight_batch_then_imports_the_waiting_article() {
        use crate::{Response, Transport};
        use std::sync::Mutex;

        struct DropSecondBatch {
            inner: Fake,
            sizes: Mutex<Vec<usize>>,
        }

        impl Transport for DropSecondBatch {
            fn send(&self, method: Method, url: &str, headers: &[(&str, &str)], body: Option<(&str, &[u8])>) -> Result<Response, Error> {
                if method == Method::Post && url.ends_with("/highlights") {
                    let payload: serde_json::Value = serde_json::from_slice(body.unwrap().1).unwrap();
                    let mut sizes = self.sizes.lock().unwrap();
                    sizes.push(payload["highlights"].as_array().unwrap().len());
                    if sizes.len() == 2 {
                        return Err(Error::Offline);
                    }
                }
                self.inner.send(method, url, headers, body)
            }
        }

        let flaky = DropSecondBatch { inner: Fake::memory(), sizes: Mutex::default() };
        let api = signed_api(&flaky);
        let words = "The tide came in slowly over the flats, and the birds lifted as it reached them. ".repeat(8);
        let html = format!("<html><head><title>Tide</title></head><body><article><h1>Tide</h1><p>{words}</p></article></body></html>");
        flaky.inner.stage_incoming("save", "queue", "https://shore.example/tide", Some("Tide"), html.as_bytes());

        let (mac, phone) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());
        let mut library = Library::open(mac.path()).unwrap();
        let mut tides = book("Tides");
        tides.chapters[0].text = "Sea ".repeat(501);
        library.insert(&tides).unwrap();
        let all: Vec<_> = (0..501).map(|i| Highlight { chapter: 0, start: 4 * i, end: 4 * i + 3, words: "Sea".into(), made: i as u64 + 1 }).collect();
        library.set_highlights(&tides.id, &all).unwrap();

        assert_eq!(sync(&api, mac.path()).unwrap_err(), Error::Offline);
        assert_eq!(*flaky.sizes.lock().unwrap(), [500, 1]);
        let retried = sync(&api, mac.path()).unwrap();
        assert_eq!(retried.imported.len(), 1);
        assert_eq!(retried.imported[0].title, "Tide");
        settle(&api, &retried.settled).unwrap();
        assert_eq!(sync(&api, mac.path()).unwrap(), Outcome::default());
        assert_eq!(sync(&api, phone.path()).unwrap().highlights, vec![(tides.id, all)]);
        assert_eq!(*flaky.sizes.lock().unwrap(), [500, 1, 1]);
    }

    #[test]
    fn network_failure_after_importing_an_incoming_item_never_loses_it() {
        use crate::transport::{Response, Transport};
        use std::sync::atomic::{AtomicBool, Ordering};

        struct DropSecondIncoming<'a> {
            inner: &'a Fake,
            second_id: String,
            dropped: AtomicBool,
        }

        impl Transport for DropSecondIncoming<'_> {
            fn send(&self, method: Method, url: &str, headers: &[(&str, &str)], body: Option<(&str, &[u8])>) -> Result<Response, Error> {
                if method == Method::Get && url.contains(&format!("/v1/incoming/{}/file", self.second_id)) && !self.dropped.swap(true, Ordering::Relaxed) {
                    return Err(Error::Offline);
                }
                self.inner.send(method, url, headers, body)
            }
        }

        let fake = Fake::memory();
        let words = "The tide came in slowly over the flats, and the birds lifted as it reached them. ".repeat(8);
        let html = |title: &str| format!("<!doctype html><html><head><title>{title}</title></head><body><article><h1>{title}</h1><p>{words}</p></article></body></html>");
        let _first_id = fake.stage_incoming("save", "queue", "https://shore.example/one", Some("First"), html("First").as_bytes());
        let second_id = fake.stage_incoming("save", "queue", "https://shore.example/two", Some("Second"), html("Second").as_bytes());

        let begun = crate::account::begin(&fake, crate::FAKE_SERVER, "inkling://callback", "test").unwrap();
        let token = begun.finish(&fake, &crate::fake_way_back(&begun.url).unwrap()).unwrap().token(&fake).unwrap();
        let flaky = DropSecondIncoming { inner: &fake, second_id, dropped: AtomicBool::new(false) };
        let api = Api::new(&flaky, crate::FAKE_SERVER, token);

        let dir = tempfile::tempdir().unwrap();
        let mut library = Library::open(dir.path()).unwrap();

        // First sync imports First, then goes offline on Second: First is still returned and recorded.
        let partial = sync(&api, dir.path()).unwrap();
        assert_eq!(partial.imported.len(), 1);
        assert_eq!(partial.imported[0].title, "First");
        assert!(!partial.problems.is_empty());
        library.add(&partial.imported[0]).unwrap();
        settle(&api, &partial.settled).unwrap();

        // Second sync recovers and imports Second as well; neither article is lost.
        let rest = sync(&api, dir.path()).unwrap();
        assert_eq!(rest.imported.len(), 1);
        assert_eq!(rest.imported[0].title, "Second");
        library.add(&rest.imported[0]).unwrap();
        assert_eq!(library.entries().len(), 2);
    }

    #[test]
    fn a_first_sync_cut_short_goes_on_from_the_books_it_has() {
        use crate::transport::{Response, Transport};
        use std::sync::Mutex;

        struct DropThirdBook {
            inner: Fake,
            fetched: Mutex<Vec<String>>,
        }

        impl Transport for DropThirdBook {
            fn send(&self, method: Method, url: &str, headers: &[(&str, &str)], body: Option<(&str, &[u8])>) -> Result<Response, Error> {
                if method == Method::Get && url.contains("/v1/books/") && url.ends_with("/file") {
                    let mut fetched = self.fetched.lock().unwrap();
                    fetched.push(url.to_string());
                    if fetched.len() == 3 {
                        return Err(Error::Offline);
                    }
                }
                self.inner.send(method, url, headers, body)
            }
        }

        let flaky = DropThirdBook { inner: Fake::memory(), fetched: Mutex::default() };
        let api = signed_api(&flaky);
        let (mac, phone) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());
        let mut source = Library::open(mac.path()).unwrap();
        for title in ["One", "Two", "Three", "Four"] {
            source.insert(&book(title)).unwrap();
        }
        sync(&api, mac.path()).unwrap();

        let mut library = Library::open(phone.path()).unwrap();
        for (came, stopped) in [(2, true), (2, false)] {
            let pass = sync(&api, phone.path()).unwrap();
            assert_eq!((pass.books.len(), !pass.problems.is_empty()), (came, stopped));
            for entry in pass.books {
                library.record(entry).unwrap();
            }
        }
        assert_eq!(library.entries().len(), 4);
        assert_eq!(flaky.fetched.lock().unwrap().len(), 5, "only the book that was cut off is fetched twice");
    }

    #[test]
    fn an_item_this_device_cannot_store_waits_and_one_nobody_can_read_does_not() {
        let fake = Fake::memory();
        let api = signed_api(&fake);
        let words = "The tide came in slowly over the flats, and the birds lifted as it reached them. ".repeat(8);
        let html = format!("<html><head><title>Tide</title></head><body><article><h1>Tide</h1><p>{words}</p></article></body></html>");
        fake.stage_incoming("save", "queue", "https://shore.example/tide", Some("Tide"), html.as_bytes());
        fake.stage_incoming("save", "queue", "https://shore.example/empty", Some("Empty"), b"<html></html>");
        fake.stage_upload("9", "epub", b"no book");

        // Files where the library's folders belong fail every write, as a full disk would.
        let dir = tempfile::tempdir().unwrap();
        let blocked = ["originals", "incoming"].map(|name| dir.path().join(name));
        for path in &blocked {
            fs::write(path, b"").unwrap();
        }
        let states = || fake.with(|s| (s.inbox[0].state.clone(), s.incoming[0].state.clone(), s.incoming[1].state.clone()));
        let failed = sync(&api, dir.path()).unwrap();
        assert!(failed.imported.is_empty() && failed.settled.is_empty());
        assert_eq!(failed.problems.len(), 2, "{:?}", failed.problems);
        assert_eq!(states(), ("waiting".into(), "waiting".into(), "failed".into()));

        for path in &blocked {
            fs::remove_file(path).unwrap();
        }
        let stored = sync(&api, dir.path()).unwrap();
        assert_eq!(stored.imported.len(), 1);
        assert_eq!(states(), ("failed".into(), "waiting".into(), "failed".into()), "the server keeps its copy until the index has the book");
        settle(&api, &stored.settled).unwrap();
        assert_eq!(states().1, "imported");
    }
}
