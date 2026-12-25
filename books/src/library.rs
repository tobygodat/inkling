//! The books on disk, in the data dir:
//! - `library.json`: one entry per book (id, title, author, format, position, added time).
//! - `books/<id>.json`: the parsed book, its chapters in Markdown. Named by the hash of the file
//!   it came from, so importing the same file again reuses it, and two imports writing it at once
//!   write the same.
//! - `originals/<id>.epub` or `.pdf`: the file as it was added, so a newer parser can read it
//!   again without the reader adding the book again.
//! - `images/<id>/<n>.<ext>`: the images the chapters show, `icon.<ext>` for an article's site, and
//!   `asked` once that site has been asked for what the article lacks.
//! - `covers/<id>.<ext>`: the cover image an EPUB names.
//! - `highlights/<id>.json`: the passages the reader highlighted (`crate::highlights`).
//!
//! Every write goes to a temporary file first and is renamed into place, the parsed book last.

use std::collections::{HashMap, HashSet};
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

use crate::article::Artwork;
use crate::book::{Book, BookId, Format, Moved, Position};
use crate::highlights::{self, Highlight};
use crate::import::{self, ImportError};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Entry {
    pub id: BookId,
    pub title: String,
    pub author: Option<String>,
    pub format: Format,
    #[serde(default)]
    pub position: Position,
    /// Seconds since the Unix epoch.
    pub added: u64,
    /// How many chapters the book has, for the progress line on its cover.
    #[serde(default)]
    pub chapters: usize,
    /// The cover's file name in `covers/`, for a book that has one.
    #[serde(default)]
    pub cover: Option<String>,
    /// When the book was last opened, in seconds since the Unix epoch, or 0 if never.
    #[serde(default)]
    pub opened: u64,
    /// When `position` last changed, in milliseconds since the Unix epoch, or 0 if never. Sync
    /// keeps the later of two devices' positions by this.
    #[serde(default)]
    pub position_at: u64,
    /// When it was archived, in seconds since the Unix epoch, or 0 while it is still to read.
    #[serde(default)]
    pub archived: u64,
    /// An article's site for its row: the site's own name, else its address's host.
    #[serde(default)]
    pub site: Option<String>,
    /// How many words it has, for how long it takes to read. 0 for one added before this was kept.
    #[serde(default)]
    pub words: usize,
    /// An article's summary of itself, for its row.
    #[serde(default)]
    pub excerpt: Option<String>,
    /// An article's first picture, its path relative to the library's folder, for its row.
    #[serde(default)]
    pub picture: Option<String>,
    /// An article's site icon, its path relative to the library's folder, independent of the article picture.
    #[serde(default)]
    pub icon: Option<String>,
    /// Whether this item landed in the Inbox (from a feed or newsletter) rather than the Queue.
    #[serde(default)]
    pub inbox: bool,
    /// Whether it came by email: the Worker keeps a newsletter at `/newsletters/<id>` (TOB-554).
    #[serde(default)]
    pub newsletter: bool,
    /// Where each chapter the book was added with is now, once a newer parse divided it into other
    /// chapters. The server and other devices may still have it as it was.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub moved: Vec<Moved>,
}

/// How far through counts as finished, as in the app's `Item.isFinished`.
const FINISHED: f32 = 0.98;

impl Entry {
    /// How far through the whole book, in `0.0..=1.0`, counting chapters as equal.
    pub fn progress(&self) -> f32 {
        progress(self.position, self.chapters)
    }

    /// The place to give a copy of the book that has `chapters` of them.
    pub fn position_among(&self, chapters: usize) -> Position {
        match chapters {
            n if n == self.chapters => self.position,
            n if n == self.moved.len() => still_finished(self.position, self.chapters, self.position.before(&self.moved), n),
            n => scaled(self.position, self.chapters, n),
        }
    }

    /// Where `position`, in a copy of the book that has `chapters` of them, is in this one.
    fn position_from(&self, position: Position, chapters: usize) -> Position {
        match chapters {
            n if n == self.chapters => position,
            n if n == self.moved.len() => still_finished(position, n, position.after(&self.moved), self.chapters),
            n => scaled(position, n, self.chapters),
        }
    }
}

fn progress(position: Position, chapters: usize) -> f32 {
    if chapters == 0 {
        return 0.0;
    }
    ((position.chapter as f32 + position.fraction) / chapters as f32).clamp(0.0, 1.0)
}

/// `to`, or the end when `from` was as good as there: a book finished in one copy, by its number
/// of chapters, is finished in the other.
fn still_finished(from: Position, chapters: usize, to: Position, among: usize) -> Position {
    if progress(from, chapters) >= FINISHED && progress(to, among) < FINISHED {
        return Position { chapter: among.saturating_sub(1), fraction: 1.0 };
    }
    to
}

/// The same share of the whole book, for two copies whose chapters can't be matched.
fn scaled(position: Position, from: usize, to: usize) -> Position {
    if from == 0 || to == 0 {
        return position;
    }
    let at = (position.chapter as f32 + position.fraction) / from as f32 * to as f32;
    let chapter = (at as usize).min(to - 1);
    Position { chapter, fraction: (at - chapter as f32).min(1.0) }
}

#[derive(Debug)]
pub struct Library {
    dir: PathBuf,
    entries: Vec<Entry>,
    /// Set while a [`Batch`] is open: whether it has changed the index.
    unsaved: Option<bool>,
}

/// Changes to a [`Library`] that write its index once, at [`Batch::commit`]. One dropped on the way
/// out of an error still keeps what was done before it.
pub struct Batch<'a> {
    library: &'a mut Library,
    before: Vec<Entry>,
}

impl Batch<'_> {
    pub fn commit(mut self) -> io::Result<()> {
        self.finish()
    }

    fn finish(&mut self) -> io::Result<()> {
        if self.library.unsaved.take() != Some(true) {
            return Ok(());
        }
        // Listed only in memory, a book would look added already the next time and never be saved.
        self.library.save().inspect_err(|_| self.library.entries = std::mem::take(&mut self.before))
    }
}

impl Drop for Batch<'_> {
    fn drop(&mut self) {
        let _ = self.finish();
    }
}

impl std::ops::Deref for Batch<'_> {
    type Target = Library;
    fn deref(&self) -> &Library {
        self.library
    }
}

impl std::ops::DerefMut for Batch<'_> {
    fn deref_mut(&mut self) -> &mut Library {
        self.library
    }
}

#[derive(Serialize, Deserialize)]
struct Index {
    books: Vec<Entry>,
}

impl Library {
    /// Opens the library in `dir`, creating it if needed. A missing or damaged index reads as
    /// an empty library rather than failing the launch.
    pub fn open(dir: impl Into<PathBuf>) -> io::Result<Library> {
        let dir = dir.into();
        fs::create_dir_all(dir.join("books"))?;
        let entries = fs::read(dir.join("library.json"))
            .ok()
            .and_then(|bytes| serde_json::from_slice::<Index>(&bytes).ok())
            .map(|i| i.books)
            .unwrap_or_default();
        Ok(Library { dir, entries, unsaved: None })
    }

    /// Holds the index's writes back until the batch commits.
    pub fn batch(&mut self) -> Batch<'_> {
        self.unsaved = Some(false);
        Batch { before: self.entries.clone(), library: self }
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    /// Newest first.
    pub fn entries(&self) -> &[Entry] {
        &self.entries
    }

    /// Where a book's cover image is on disk, if it has one.
    pub fn cover_path(&self, entry: &Entry) -> Option<PathBuf> {
        entry.cover.as_ref().map(|name| self.dir.join("covers").join(name))
    }

    /// Where an article's first picture is on disk, if it has one.
    pub fn picture_path(&self, entry: &Entry) -> Option<PathBuf> {
        entry.picture.as_ref().map(|path| self.dir.join(path))
    }

    /// Where an article's site icon is on disk, if it has one.
    pub fn icon_path(&self, entry: &Entry) -> Option<PathBuf> {
        entry.icon.as_ref().map(|path| self.dir.join(path))
    }

    pub fn entry(&self, id: &BookId) -> Option<&Entry> {
        self.entries.iter().find(|e| &e.id == id)
    }

    /// Records a book [`prepare`] wrote. The same book again keeps its entry and its place, which
    /// follows its words when a newer parse changed the chapters.
    pub fn add(&mut self, book: &Prepared) -> io::Result<&Entry> {
        self.add_from_source(book, 0.0, false)
    }

    /// Import the reading state in the same index write as a new item. Another
    /// provider offering the same book never gets to change the reader's place.
    pub fn add_from_source(&mut self, book: &Prepared, progress: f32, archived: bool) -> io::Result<&Entry> {
        let at = match self.entries.iter().position(|e| e.id == book.id) {
            Some(at) => {
                let entry = &mut self.entries[at];
                let before = entry.clone();
                if entry.cover.is_none() && book.cover.is_some() {
                    entry.cover = book.cover.clone();
                }
                if entry.site.is_none() {
                    entry.site = book.site.clone();
                }
                if entry.words == 0 {
                    entry.words = book.words;
                }
                if entry.excerpt.is_none() {
                    entry.excerpt = book.excerpt.clone();
                }
                if entry.picture.as_ref().is_none_or(|p| !self.dir.join(p).is_file()) && book.picture.is_some() {
                    entry.picture = book.picture.clone();
                }
                if entry.icon.as_ref().is_none_or(|p| !self.dir.join(p).is_file()) && book.icon.is_some() {
                    entry.icon = book.icon.clone();
                }
                entry.newsletter |= book.newsletter;
                if let Some(moved) = &book.moved {
                    if !entry.moved.is_empty() {
                        entry.moved = Moved::again(&entry.moved, moved);
                    } else if entry.chapters != book.chapters {
                        entry.moved = moved.clone();
                    }
                    // It isn't a new place, so its time stays and no other device moves.
                    entry.position = still_finished(entry.position, entry.chapters, entry.position.after(moved), book.chapters);
                    (entry.title, entry.author, entry.chapters) = (book.title.clone(), book.author.clone(), book.chapters);
                    entry.words = book.words;
                    entry.excerpt = book.excerpt.clone();
                }
                if *entry != before {
                    self.save()?;
                }
                at
            }
            None => {
                let chapters = book.chapters.max(1);
                let overall = if progress.is_finite() { progress.clamp(0.0, 1.0) } else { 0.0 };
                let at = overall * chapters as f32;
                let chapter = (at as usize).min(chapters - 1);
                let entry = Entry {
                    id: book.id.clone(),
                    title: book.title.clone(),
                    author: book.author.clone(),
                    format: book.format,
                    position: Position { chapter, fraction: at - chapter as f32 },
                    added: now(),
                    chapters: book.chapters,
                    cover: book.cover.clone(),
                    opened: 0,
                    position_at: if overall > 0.0 { now_millis() } else { 0 },
                    archived: if archived { now() } else { 0 },
                    site: book.site.clone(),
                    words: book.words,
                    excerpt: book.excerpt.clone(),
                    picture: book.picture.clone(),
                    icon: book.icon.clone(),
                    inbox: book.inbox,
                    newsletter: book.newsletter,
                    moved: vec![],
                };
                self.entries.insert(0, entry);
                if let Err(e) = self.save() {
                    // Listed only in memory, it would look added already the next time and never be saved.
                    self.entries.remove(0);
                    return Err(e);
                }
                0
            }
        };
        Ok(&self.entries[at])
    }

    /// Stores an already parsed book and records it, as an import of its file would.
    pub fn insert(&mut self, book: &Book) -> io::Result<&Entry> {
        store(&self.dir, book)?;
        self.add(&Prepared::of(book))
    }

    pub fn load(&self, id: &BookId) -> io::Result<Book> {
        load(&self.dir, id)
    }

    /// The book opened most recently, for going back to it.
    pub fn last_opened(&self) -> Option<&Entry> {
        self.entries.iter().filter(|e| e.opened > 0).max_by_key(|e| e.opened)
    }

    /// Records that the book was opened now.
    pub fn opened(&mut self, id: &BookId) -> io::Result<()> {
        let latest = self.entries.iter().map(|e| e.opened).max().unwrap_or(0);
        let Some(entry) = self.entries.iter_mut().find(|e| &e.id == id) else { return Ok(()) };
        // Later than any book opened before, even within the same second.
        entry.opened = now().max(latest + 1);
        self.save()
    }

    /// Takes the book out of the library: its entry, and every file kept under its id (the parsed
    /// book, the original, the cover, the images and anything else stored by id) move to
    /// `.removed/<id>/` until [`Library::restore`] puts them back or [`Library::forget`] deletes them.
    pub fn remove(&mut self, id: &BookId) -> io::Result<Removed> {
        let Some(at) = self.entries.iter().position(|e| &e.id == id) else {
            return Err(io::Error::new(io::ErrorKind::NotFound, "the book isn't in the library"));
        };
        let aside = self.aside(id);
        let _ = fs::remove_dir_all(&aside);
        for (from, to) in self.stored_under(id, &self.dir, &aside)? {
            fs::create_dir_all(to.parent().unwrap_or(&aside))?;
            fs::rename(from, to)?;
        }
        let entry = self.entries.remove(at);
        self.save()?;
        Ok(Removed { entry, at })
    }

    /// Puts a removed book back where it was, with everything it had.
    pub fn restore(&mut self, removed: Removed) -> io::Result<()> {
        let aside = self.aside(&removed.entry.id);
        if aside.is_dir() {
            for (from, to) in self.stored_under(&removed.entry.id, &aside, &self.dir)? {
                fs::create_dir_all(to.parent().unwrap_or(&self.dir))?;
                fs::rename(from, to)?;
            }
            let _ = fs::remove_dir_all(&aside);
        }
        let at = removed.at.min(self.entries.len());
        self.entries.insert(at, removed.entry);
        self.save()
    }

    /// Deletes what a removed book left aside, once it can no longer come back.
    pub fn forget(&self, removed: Removed) {
        let _ = fs::remove_dir_all(self.aside(&removed.entry.id));
    }

    /// Deletes what books removed before the last quit left aside: they can no longer come back.
    /// Only the app calls it, at launch, so a reader opening the library meanwhile never does.
    pub fn forget_removed(&self) {
        let _ = fs::remove_dir_all(self.dir.join(REMOVED));
    }

    fn aside(&self, id: &BookId) -> PathBuf {
        self.dir.join(REMOVED).join(&id.0)
    }

    /// Each file or folder in a folder of `from` named for the book, paired with the same place
    /// under `to`.
    fn stored_under(&self, id: &BookId, from: &Path, to: &Path) -> io::Result<Vec<(PathBuf, PathBuf)>> {
        let mut found = vec![];
        for folder in fs::read_dir(from)?.flatten() {
            let name = folder.file_name();
            if name == REMOVED || !folder.path().is_dir() {
                continue;
            }
            for item in fs::read_dir(folder.path())?.flatten() {
                let path = item.path();
                if path.file_stem().is_some_and(|stem| stem == id.0.as_str()) {
                    found.push((path, to.join(&name).join(item.file_name())));
                }
            }
        }
        Ok(found)
    }

    pub fn set_position(&mut self, id: &BookId, position: Position) -> io::Result<()> {
        let Some(entry) = self.entries.iter_mut().find(|e| &e.id == id) else { return Ok(()) };
        if entry.position == position {
            return Ok(());
        }
        entry.position = position;
        entry.position_at = now_millis().max(entry.position_at + 1);
        self.save()
    }

    /// Archives the book, or brings it back to read when `archived` is false.
    pub fn set_archived(&mut self, id: &BookId, archived: bool) -> io::Result<()> {
        let Some(entry) = self.entries.iter_mut().find(|e| &e.id == id) else { return Ok(()) };
        if (entry.archived > 0) == archived {
            return Ok(());
        }
        entry.archived = if archived { now() } else { 0 };
        self.save()
    }

    /// Marks an item as in the Inbox, or moves it out to the Queue when `inbox` is false.
    pub fn set_inbox(&mut self, id: &BookId, inbox: bool) -> io::Result<()> {
        let Some(entry) = self.entries.iter_mut().find(|e| &e.id == id) else { return Ok(()) };
        if entry.inbox == inbox {
            return Ok(());
        }
        entry.inbox = inbox;
        self.save()
    }

    /// Records a book another device added, whose parsed file is already stored here. A book
    /// already in the library is left as it is.
    pub fn record(&mut self, entry: Entry) -> io::Result<()> {
        if self.entry(&entry.id).is_some() {
            return Ok(());
        }
        let at = self.entries.iter().position(|e| e.added <= entry.added).unwrap_or(self.entries.len());
        self.entries.insert(at, entry);
        self.save()
    }

    /// Takes a place read on another device, if it was read there after here. Returns whether it did.
    pub fn take_position(&mut self, id: &BookId, position: Position, chapters: usize, at: u64) -> io::Result<bool> {
        let Some(entry) = self.entries.iter_mut().find(|e| &e.id == id) else { return Ok(false) };
        if at <= entry.position_at {
            return Ok(false);
        }
        entry.position = entry.position_from(position, chapters);
        entry.position_at = at;
        self.save()?;
        Ok(true)
    }

    /// The articles to ask their sites about for [`finish_article`], with their addresses: the first
    /// of each site whose icon no article has yet, and each one kept only as a placeholder. An article
    /// is asked about once, so what a site won't give is left alone.
    pub fn unfinished(&self) -> Vec<(BookId, String)> {
        let mut sites = HashSet::new();
        let articles = self.entries.iter().filter(|e| e.format == Format::Article && !e.newsletter && !asked_path(&self.dir, &e.id).exists());
        articles
            .filter(|e| !self.has_icon(e) || e.words < 20)
            .filter_map(|e| {
                let book = self.load(&e.id).ok()?;
                let url = book.source.as_ref().map(|s| s.url.clone()).filter(|url| url.starts_with("http"))?;
                let site = host(&url)?;
                (is_placeholder(&book) || (!self.has_icon(e) && sites.insert(site))).then(|| (e.id.clone(), url))
            })
            .collect()
    }

    /// Gives each article without its site's icon the one another article from that site has.
    /// Returns whether any got one.
    pub fn share_icons(&mut self) -> io::Result<bool> {
        let (with, without): (Vec<_>, Vec<_>) = self.entries.iter().filter(|e| e.format == Format::Article && !e.newsletter).partition(|e| self.has_icon(e));
        if with.is_empty() || without.is_empty() {
            return Ok(false);
        }
        let site = |e: &Entry| self.load(&e.id).ok().and_then(|book| host(&book.source.as_ref()?.url));
        let icons: HashMap<String, PathBuf> = with.iter().rev().filter_map(|e| Some((site(e)?, self.icon_path(e)?))).collect();
        let mut given = vec![];
        for entry in without {
            let Some(icon) = site(entry).and_then(|site| icons.get(&site)) else { continue };
            if let Some(path) = store_artwork(&self.dir, &entry.id, Artwork::Icon, &fs::read(icon)?)? {
                given.push((entry.id.clone(), path));
            }
        }
        for (id, path) in &given {
            if let Some(entry) = self.entries.iter_mut().find(|e| &e.id == id) {
                entry.icon = Some(path.clone());
            }
        }
        if !given.is_empty() {
            self.save()?;
        }
        Ok(!given.is_empty())
    }

    fn has_icon(&self, entry: &Entry) -> bool {
        self.icon_path(entry).is_some_and(|path| path.is_file())
    }

    /// A book's highlights, in reading order.
    pub fn highlights(&self, id: &BookId) -> Vec<Highlight> {
        highlights::load(&self.dir, id)
    }

    pub fn set_highlights(&self, id: &BookId, all: &[Highlight]) -> io::Result<()> {
        highlights::save(&self.dir, id, all)
    }

    fn save(&mut self) -> io::Result<()> {
        if let Some(unsaved) = &mut self.unsaved {
            *unsaved = true;
            return Ok(());
        }
        let index = Index { books: self.entries.clone() };
        write_atomic(&self.dir.join("library.json"), &serde_json::to_vec_pretty(&index).map_err(io::Error::other)?)
    }
}

/// Where a removed book's files wait for an undo.
const REMOVED: &str = ".removed";

/// A book taken out of the library, which can still come back.
#[derive(Debug)]
pub struct Removed {
    pub entry: Entry,
    /// Its place in the list.
    at: usize,
}

/// What an import leaves for the library to record: the book is already on disk.
#[derive(Clone, Debug, PartialEq)]
pub struct Prepared {
    pub id: BookId,
    pub title: String,
    pub author: Option<String>,
    pub format: Format,
    pub chapters: usize,
    pub cover: Option<String>,
    /// Where the chapters of the text this one replaced are now, when it replaced one.
    pub moved: Option<Vec<Moved>>,
    pub site: Option<String>,
    pub words: usize,
    pub excerpt: Option<String>,
    pub picture: Option<String>,
    pub icon: Option<String>,
    pub inbox: bool,
    pub newsletter: bool,
}

/// Reads, parses and stores the book at `path` under `dir`, without touching the index, so it
/// runs on any thread. A book already stored by this parser is read back instead of parsed again;
/// one stored by an older parser is parsed again, which upgrades it in place.
pub fn prepare(dir: &Path, path: &Path) -> Result<Prepared, ImportError> {
    let unreadable = |e: io::Error| ImportError::Unreadable(e.to_string().to_lowercase());
    let bytes = fs::read(path).map_err(unreadable)?;
    let id = import::book_id(&bytes);
    let stored = load(dir, &id).ok();
    let (book, moved) = match stored {
        Some(book) if book.is_current() => {
            keep_original(dir, &book, &bytes).map_err(unreadable)?;
            (book, None)
        }
        old => {
            let book = parse_and_store(dir, path, &bytes)?;
            let moved = old.map(|old| Moved::all(&old, &book));
            (book, moved)
        }
    };
    let mut prepared = Prepared::of(&book);
    prepared.moved = moved;
    if book.format == Format::Epub {
        prepared.cover = store_cover(dir, &id, &bytes);
    }
    Ok(prepared)
}

/// Parses and stores the web page `html`, saved from `url`, under `dir`, as [`prepare`] does for
/// a file: without touching the index, so it runs on any thread. The page's HTML is kept in
/// `originals/` and its pictures, fetched through `fetch`, in `images/<id>/`. An article already
/// stored keeps its prose and reading state when missing images and notes are restored.
pub fn prepare_article(dir: &Path, url: &str, html: &str, fetch: &mut dyn FnMut(&str) -> Option<Vec<u8>>) -> Result<Prepared, ImportError> {
    let id = crate::article::article_id(url);
    if let Ok(book) = load(dir, &id) {
        let upgrade = match recover_text(dir, &book, url, html, fetch)? {
            None => recover_notes(dir, &book, url, html)?,
            recovered => recovered,
        };
        return restored(dir, &book, upgrade, url, html, &[Artwork::Lead, Artwork::Icon], fetch);
    }
    let parsed = crate::article::parse(url, html, fetch)?;
    let lead = parsed.lead.clone();
    let icon = parsed.icon.clone();
    let book = store_parsed(dir, parsed, html.as_bytes())?;
    let mut prepared = Prepared::of(&book);
    if prepared.picture.is_none() {
        prepared.picture = lead;
    }
    prepared.icon = icon;
    Ok(prepared)
}

/// Gives an article what it was saved without: its site's icon, or its words when only the page's
/// loading placeholder was kept. `html` is the page as it is served now, or nothing when it can't be
/// had. Nothing else about the article changes, and [`Library::unfinished`] never names it again.
pub fn finish_article(dir: &Path, id: &BookId, html: &str, fetch: &mut dyn FnMut(&str) -> Option<Vec<u8>>) -> Result<Prepared, ImportError> {
    let unreadable = |e: io::Error| ImportError::Unreadable(e.to_string());
    let book = load(dir, id).map_err(unreadable)?;
    let url = book.source.as_ref().map(|s| s.url.clone()).unwrap_or_default();
    let finished = recover_text(dir, &book, &url, html, fetch).and_then(|text| restored(dir, &book, text, &url, html, &[Artwork::Icon], fetch));
    let asked = asked_path(dir, id);
    fs::create_dir_all(asked.parent().unwrap_or(dir)).and_then(|()| write_atomic(&asked, b"")).map_err(unreadable)?;
    finished
}

/// Says that an article's site has been asked for what the article lacks.
fn asked_path(dir: &Path, id: &BookId) -> PathBuf {
    dir.join(import::image_dir(id)).join("asked")
}

/// What the library records of a stored article once `upgrade` has taken `book`'s place, with the
/// artwork of `kinds` it lacks fetched from the page.
fn restored(
    dir: &Path,
    book: &Book,
    upgrade: Option<Book>,
    url: &str,
    html: &str,
    kinds: &[Artwork],
    fetch: &mut dyn FnMut(&str) -> Option<Vec<u8>>,
) -> Result<Prepared, ImportError> {
    let mut prepared = Prepared::of(upgrade.as_ref().unwrap_or(book));
    prepared.moved = upgrade.as_ref().map(|upgrade| Moved::all(book, upgrade));
    prepared.picture = prepared.picture.filter(|path| dir.join(path).is_file());
    let head = crate::article::head_images(html, url);
    for &kind in kinds {
        let slot = match kind {
            Artwork::Lead => &mut prepared.picture,
            Artwork::Icon => &mut prepared.icon,
        };
        if slot.is_some() {
            continue;
        }
        *slot = stored_image(dir, &book.id, kind);
        if slot.is_none()
            && let Some((_, bytes)) = head.fetch(kind, fetch)
        {
            *slot = store_artwork(dir, &book.id, kind, &bytes).map_err(|e| ImportError::Unreadable(e.to_string()))?;
        }
    }
    Ok(prepared)
}

/// Whether all that was kept of an article is what its page shows while it loads.
fn is_placeholder(book: &Book) -> bool {
    matches!(book.chapters.as_slice(), [only] if only.text.split_once('\n').is_some_and(|(_, text)| text.trim() == "x"))
}

/// Highlights hold places in the text, so an article with any keeps the text it has.
fn has_highlights(dir: &Path, id: &BookId) -> bool {
    dir.join("highlights").join(format!("{}.json", id.0)).try_exists().unwrap_or(true)
}

/// The text of an article kept only as a placeholder: from the page saved with it, or else as the
/// site serves it now.
fn recover_text(dir: &Path, book: &Book, url: &str, html: &str, fetch: &mut dyn FnMut(&str) -> Option<Vec<u8>>) -> Result<Option<Book>, ImportError> {
    if !is_placeholder(book) || has_highlights(dir, &book.id) {
        return Ok(None);
    }
    let original = fs::read_to_string(original_path(dir, &book.id, Format::Article)).ok();
    for source in original.as_deref().into_iter().chain([html]) {
        if let Ok(new) = crate::article::parse(url, source, fetch)
            && new.book.chapters.first().is_some_and(|chapter| chapter.text.split_whitespace().count() > 20)
        {
            return store_parsed(dir, new, source.as_bytes()).map(Some);
        }
    }
    Ok(None)
}

/// Brings back missing notes. A fresh copy of the site may have changed since the reader saved it,
/// so notes are only added when removing their markup gives back exactly the saved prose.
fn recover_notes(dir: &Path, book: &Book, url: &str, html: &str) -> Result<Option<Book>, ImportError> {
    let [old] = book.chapters.as_slice() else { return Ok(None) };
    if old.text.contains("\n[^1]:") || !["footnote", "doc-noteref", "sidenote", "marginnote"].iter().any(|s| html.contains(s)) || has_highlights(dir, &book.id) {
        return Ok(None);
    }
    if let Ok(new) = crate::article::parse(url, html, &mut |_| None)
        && let [chapter] = new.book.chapters.as_slice()
        && let Some((prose, _)) = chapter.text.split_once("\n\n[^1]: ")
    {
        let mut plain = String::new();
        let mut tail = prose;
        while let Some((before, mark)) = tail.split_once("[^") {
            let Some((number, after)) = mark.split_once(']') else { return Ok(None) };
            if number.parse::<u32>().is_err() {
                return Ok(None);
            }
            plain.push_str(before);
            plain.push_str(number);
            tail = after;
        }
        plain.push_str(tail);
        plain.push('\n');
        if plain == old.text {
            let mut enriched = book.clone();
            enriched.chapters[0].text.clone_from(&chapter.text);
            store(dir, &enriched).map_err(|e| ImportError::Unreadable(e.to_string()))?;
            return Ok(Some(enriched));
        }
    }
    Ok(None)
}

pub fn store_artwork(dir: &Path, id: &BookId, kind: Artwork, bytes: &[u8]) -> io::Result<Option<String>> {
    let Some(name) = kind.filename(bytes) else { return Ok(None) };
    let rel = format!("{}/{name}", import::image_dir(id));
    fs::create_dir_all(dir.join(import::image_dir(id)))?;
    write_atomic(&dir.join(&rel), bytes)?;
    Ok(Some(rel))
}

pub fn stored_image(dir: &Path, id: &BookId, kind: Artwork) -> Option<String> {
    let stem = kind.stem();
    let rel_dir = import::image_dir(id);
    for ext in ["png", "jpg", "webp", "gif", "ico"] {
        let rel = format!("{rel_dir}/{stem}.{ext}");
        if dir.join(&rel).is_file() {
            return Some(rel);
        }
    }
    None
}

/// Reads a stored book from the library in `dir`, without the index and without writing, so it
/// runs on any thread and in a reader that must not change the library. A book stored before
/// chapters were Markdown reads as Markdown.
pub fn load(dir: &Path, id: &BookId) -> io::Result<Book> {
    let bytes = fs::read(book_path(dir, id))?;
    serde_json::from_slice(&bytes).map_err(io::Error::other)
}

/// Loads a book to read it, first parsing it again from its original when an older parser stored
/// it. The upgrade comes back for [`Library::add`] to record, which moves the place to follow its
/// chapter. A book with no original kept (one added before originals were) loads as it is.
pub fn open(dir: &Path, id: &BookId) -> io::Result<(Book, Option<Prepared>)> {
    let book = load(dir, id)?;
    // An article's pictures were fetched when it was saved, and parsing it again would fetch them
    // again, so it reads as it was stored.
    if book.is_current() || book.format == Format::Article {
        return Ok((book, None));
    }
    let original = original_path(dir, id, book.format);
    let Ok(bytes) = fs::read(&original) else { return Ok((book, None)) };
    match parse_and_store(dir, &original, &bytes) {
        Ok(new) => {
            let mut prepared = Prepared::of(&new);
            prepared.moved = Some(Moved::all(&book, &new));
            Ok((new, Some(prepared)))
        }
        Err(_) => Ok((book, None)),
    }
}

/// The file a book was added from, as the library keeps it.
pub fn original_path(dir: &Path, id: &BookId, format: Format) -> PathBuf {
    let extension = match format {
        Format::Epub => "epub",
        Format::Pdf => "pdf",
        Format::Article => "html",
    };
    dir.join("originals").join(format!("{}.{extension}", id.0))
}

/// Parses the file and stores everything it needs: the original, its images, then the book.
fn parse_and_store(dir: &Path, path: &Path, bytes: &[u8]) -> Result<Book, ImportError> {
    store_parsed(dir, import::parse(path, bytes)?, bytes)
}

/// Keeps a parse on disk: the original it came from, its pictures, then the book itself.
fn store_parsed(dir: &Path, parsed: import::Parsed, bytes: &[u8]) -> Result<Book, ImportError> {
    let unreadable = |e: io::Error| ImportError::Unreadable(e.to_string().to_lowercase());
    keep_original(dir, &parsed.book, bytes).map_err(unreadable)?;
    if !parsed.images.is_empty() {
        let images = dir.join(import::image_dir(&parsed.book.id));
        fs::create_dir_all(&images).map_err(unreadable)?;
        for (name, bytes) in &parsed.images {
            write_atomic(&images.join(name), bytes).map_err(unreadable)?;
        }
    }
    store(dir, &parsed.book).map_err(unreadable)?;
    Ok(parsed.book)
}

fn keep_original(dir: &Path, book: &Book, bytes: &[u8]) -> io::Result<()> {
    let path = original_path(dir, &book.id, book.format);
    if path.is_file() {
        return Ok(());
    }
    fs::create_dir_all(dir.join("originals"))?;
    write_atomic(&path, bytes)
}

/// Saves the EPUB's cover and returns its file name. A cover that can't be saved only costs the
/// book its picture, so the import carries on without one.
fn store_cover(dir: &Path, id: &BookId, bytes: &[u8]) -> Option<String> {
    let cover = crate::epub::cover(bytes)?;
    let name = format!("{}.{}", id.0, cover.extension);
    fs::create_dir_all(dir.join("covers")).ok()?;
    write_atomic(&dir.join("covers").join(&name), &cover.bytes).ok()?;
    Some(name)
}

impl Prepared {
    pub fn of(book: &Book) -> Prepared {
        Prepared {
            id: book.id.clone(),
            title: book.title.clone(),
            author: book.author.clone(),
            format: book.format,
            chapters: book.chapters.len(),
            cover: None,
            moved: None,
            site: book.source.as_ref().and_then(|s| s.site.clone().or_else(|| host(&s.url))),
            words: book.chapters.iter().map(|c| c.text.split_whitespace().filter(|w| w.chars().any(char::is_alphanumeric)).count()).sum(),
            excerpt: book.source.as_ref().and_then(|s| s.excerpt.clone()),
            picture: (book.format == Format::Article).then(|| book.chapters.iter().find_map(|c| first_picture(&c.text))).flatten(),
            icon: None,
            inbox: false,
            newsletter: book.source.as_ref().is_some_and(|s| s.url.contains("/newsletters/")),
        }
    }
}

/// The path of the first picture a chapter's Markdown shows from the library's folder: the
/// `![alt](path)` of a picture that was fetched, not the address of one that wasn't.
fn first_picture(markdown: &str) -> Option<String> {
    markdown.match_indices("![").find_map(|(at, _)| {
        let rest = &markdown[at + 2..];
        let target = &rest[rest.find("](")? + 2..];
        let path = target.split([')', ' ']).next()?;
        (!path.is_empty() && !path.contains("://")).then(|| path.to_string())
    })
}

/// The host of a web address, without `www.`.
fn host(url: &str) -> Option<String> {
    let rest = url.split_once("://")?.1;
    let host = rest.split(['/', '?', '#']).next()?.rsplit('@').next()?.split(':').next()?;
    let host = host.strip_prefix("www.").unwrap_or(host);
    (!host.is_empty()).then(|| host.to_lowercase())
}

fn store(dir: &Path, book: &Book) -> io::Result<()> {
    fs::create_dir_all(dir.join("books"))?;
    write_atomic(&book_path(dir, &book.id), &serde_json::to_vec(book).map_err(io::Error::other)?)
}

pub fn book_path(dir: &Path, id: &BookId) -> PathBuf {
    dir.join("books").join(format!("{}.json", id.0))
}

fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

fn now_millis() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0)
}

/// Writes `bytes` to a sibling temporary file and renames it over `path`, so a crash leaves
/// either the old file or the new one.
pub fn write_atomic(path: &Path, bytes: &[u8]) -> io::Result<()> {
    use std::sync::atomic::{AtomicU64, Ordering};
    static SEQ: AtomicU64 = AtomicU64::new(0);
    let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let tmp = path.with_file_name(format!(".{name}.{}.{}.tmp", std::process::id(), SEQ.fetch_add(1, Ordering::Relaxed)));
    fs::write(&tmp, bytes).and_then(|()| fs::rename(&tmp, path)).inspect_err(|_| {
        let _ = fs::remove_file(&tmp);
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Chapter, PARSER};

    #[test]
    fn older_article_notes_require_an_exact_prose_match_and_no_highlights() {
        let dir = tempfile::tempdir().unwrap();
        let mut lib = Library::open(dir.path()).unwrap();
        let url = "https://shore.example/tide";
        let words = "The tide came in slowly over the flats, and the birds lifted as it reached them. ".repeat(8);
        let html = format!(
            r##"<html><head><title>Notes on the tide</title></head><body>
            <article><h1>Notes on the tide</h1><p>{words}High tide<a role="doc-noteref" href="#fn1">1</a>.</p>
            <p id="fn1">At <a href="/moon">moonrise</a>.</p></article></body></html>"##
        );
        let mut old = crate::article::parse(url, &html, &mut |_| None).unwrap().book;
        let id = old.id.clone();
        let enriched = old.chapters[0].text.clone();
        old.chapters[0].text = enriched.split("\n\n[^1]:").next().unwrap().replace("[^1]", "1") + "\n";
        lib.insert(&old).unwrap();
        let repair = |html: &str| prepare_article(dir.path(), url, html, &mut |_| None).unwrap();
        repair(&html.replace("High tide", "Low tide"));
        assert_eq!(lib.load(&id).unwrap().chapters, old.chapters);
        let marks = dir.path().join("highlights").join(format!("{}.json", id.0));
        fs::create_dir_all(marks.parent().unwrap()).unwrap();
        fs::write(&marks, b"{}").unwrap();
        repair(&html);
        assert_eq!(lib.load(&id).unwrap().chapters, old.chapters);
        fs::remove_file(marks).unwrap();
        lib.set_position(&id, Position { chapter: 0, fraction: 0.6 }).unwrap();
        let prior = lib.entry(&id).unwrap().clone();
        let enriched_row = repair(&html);
        assert!(enriched_row.moved.is_some());
        assert_eq!(lib.load(&id).unwrap().chapters[0].text, enriched);
        let row = lib.add(&enriched_row).unwrap().clone();
        let (short, long) = (old.chapters[0].shown().len() as f32, Chapter { title: None, text: enriched.clone() }.shown().len() as f32);
        assert!((10.0..30.0).contains(&(long - short)), "the note counts as its text, without its address: {short} then {long}");
        assert!((row.position.fraction * long - 0.6 * short).abs() < 1.0, "the place stays on the same words: {:?}", row.position);
        assert_eq!(row.position_at, prior.position_at, "restoring notes isn't reading, so no other device moves");
        let again = repair(&html);
        assert!(again.moved.is_none(), "a second repair is a no-op");
        assert_eq!(lib.add(&again).unwrap(), &row);
    }

    #[test]
    fn a_resave_can_recover_a_streaming_placeholder_without_unarchiving_it() {
        let dir = tempfile::tempdir().unwrap();
        let mut lib = Library::open(dir.path()).unwrap();
        let url = "https://shore.example/tide";
        let html = crate::article::tests::page();
        let mut cached = crate::article::parse(url, &html, &mut |_| None).unwrap().book;
        cached.chapters[0].text = "# Old title\n\nx\n".into();
        cached.title = "Old title".into();
        let id = cached.id.clone();
        lib.insert(&cached).unwrap();
        // The page kept with it never got further than its placeholder, so its site has to be asked.
        let loading = original_path(dir.path(), &id, Format::Article);
        fs::create_dir_all(loading.parent().unwrap()).unwrap();
        fs::write(&loading, "<html><body><article><h1>Old title</h1><p>x</p></article></body></html>").unwrap();
        lib.set_position(&id, Position { chapter: 0, fraction: 1.0 }).unwrap();
        lib.set_archived(&id, true).unwrap();
        let prior = lib.entry(&id).unwrap().clone();
        assert_eq!(lib.unfinished(), [(id.clone(), url.to_string())]);
        let repaired = finish_article(dir.path(), &id, &html, &mut |_| None).unwrap();
        let row = lib.add(&repaired).unwrap();
        assert_eq!(row.title, "Notes on the tide");
        assert_eq!((row.position, row.archived, row.added), (prior.position, prior.archived, prior.added));
        assert!(row.words > 100);
        assert!(lib.load(&id).unwrap().chapters[0].text.contains("The tide came in"));
    }

    #[test]
    fn a_batch_writes_the_index_once_and_lists_nothing_it_could_not_save() {
        let dir = tempfile::tempdir().unwrap();
        let mut lib = Library::open(dir.path()).unwrap();
        let url = |n: usize| format!("https://shore.example/{n}");
        let article = |n: usize| Prepared::of(&crate::article::parse(&url(n), &crate::article::tests::page(), &mut |_| None).unwrap().book);
        let listed = || Library::open(dir.path()).unwrap().entries().len();
        let mut batch = lib.batch();
        for n in 0..3 {
            batch.add(&article(n)).unwrap();
        }
        assert_eq!((batch.entries().len(), listed()), (3, 0));
        batch.commit().unwrap();
        assert_eq!(listed(), 3);

        // An error on the way drops the batch, and what came before it stays.
        lib.batch().add(&article(3)).unwrap();
        assert_eq!((lib.entries().len(), listed()), (4, 4));

        let index = dir.path().join("library.json");
        fs::remove_file(&index).unwrap();
        fs::create_dir_all(index.join("in the way")).unwrap();
        let mut batch = lib.batch();
        batch.add(&article(4)).unwrap();
        assert!(batch.commit().is_err());
        assert_eq!(lib.entries().len(), 4);
    }

    #[test]
    fn articles_without_an_icon_ask_each_site_once_and_change_nothing_else() {
        let dir = tempfile::tempdir().unwrap();
        let mut lib = Library::open(dir.path()).unwrap();
        let html = crate::article::tests::page();
        let urls = ["https://plain.example/a", "https://shore.example/salt", "https://www.shore.example/tide"];
        for url in urls {
            let bare = crate::article::parse(url, &html, &mut |_| None).unwrap().book;
            lib.insert(&bare).unwrap();
        }
        let [plain, salt, tide] = urls.map(crate::article::article_id);
        lib.set_position(&salt, Position { chapter: 0, fraction: 0.4 }).unwrap();
        lib.set_archived(&salt, true).unwrap();
        lib.set_highlights(&tide, &[Highlight { chapter: 0, start: 2, end: 9, words: "Notes".into(), made: 1 }]).unwrap();
        let before = lib.entries().to_vec();
        let texts = |lib: &Library| [&plain, &salt, &tide].map(|id| lib.load(id).unwrap());
        let read = texts(&lib);
        assert!(!lib.share_icons().unwrap(), "no article has an icon to give yet");
        assert_eq!(lib.unfinished(), [(tide.clone(), urls[2].to_string()), (plain.clone(), urls[0].to_string())], "one article speaks for its site");

        let mut asked = vec![];
        let page = html.replace("<head>", r#"<head><link rel="icon" href="/mark.png">"#);
        let got = finish_article(dir.path(), &tide, &page, &mut |url| {
            asked.push(url.to_string());
            Some(crate::article::tests::PNG.to_vec())
        })
        .unwrap();
        assert_eq!(asked, ["https://www.shore.example/mark.png"], "only the icon is fetched");
        lib.add(&got).unwrap();
        assert!(lib.share_icons().unwrap());
        let nothing = finish_article(dir.path(), &plain, "", &mut |_| None).unwrap();
        lib.add(&nothing).unwrap();
        assert_eq!(lib.unfinished(), [], "a site that gave nothing isn't asked again");

        let icons = lib.entries().iter().map(|e| lib.has_icon(e)).collect::<Vec<_>>();
        assert_eq!(icons, [true, true, false]);
        let mut after = Library::open(dir.path()).unwrap().entries().to_vec();
        after.iter_mut().for_each(|e| e.icon = None);
        assert_eq!(after, before, "the order, the places and the Archive stay as they were");
        assert_eq!(texts(&lib), read);
        assert_eq!(lib.highlights(&tide).len(), 1);
    }

    #[test]
    fn a_provider_can_set_the_initial_shelf_and_place_but_cannot_move_an_existing_book() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("a.epub");
        fs::write(&file, crate::epub::tests::sample()).unwrap();
        let mut library = Library::open(dir.path().join("library")).unwrap();
        let book = prepare(library.dir(), &file).unwrap();
        let initial = library.add_from_source(&book, 1.0, true).unwrap().clone();
        assert_eq!(initial.position, Position { chapter: book.chapters - 1, fraction: 1.0 });
        assert!(initial.archived > 0);
        library.set_archived(&book.id, false).unwrap();
        library.set_position(&book.id, Position { chapter: 0, fraction: 0.3 }).unwrap();
        let saved = library.entry(&book.id).unwrap().clone();
        assert_eq!(library.add_from_source(&book, 0.7, true).unwrap(), &saved);
        assert_eq!(Library::open(library.dir()).unwrap().entry(&book.id), Some(&saved));
    }

    #[test]
    fn importing_twice_reuses_the_entry_and_its_position() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("small.epub");
        fs::write(&file, crate::epub::tests::sample()).unwrap();

        let mut lib = Library::open(dir.path().join("data")).unwrap();
        let first = prepare(lib.dir(), &file).unwrap();
        let id = lib.add(&first).unwrap().id.clone();
        lib.set_position(&id, Position { chapter: 1, fraction: 0.5 }).unwrap();

        let again = prepare(lib.dir(), &file).unwrap();
        assert_eq!(again, first);
        lib.add(&again).unwrap();
        assert_eq!(lib.entries().len(), 1);

        let stamped = lib.entries()[0].position_at;
        assert!(stamped > 0, "a new position is stamped");
        lib.set_position(&id, Position { chapter: 1, fraction: 0.5 }).unwrap();
        assert_eq!(lib.entries()[0].position_at, stamped, "the same position again keeps its stamp");
        lib.set_position(&id, Position { chapter: 1, fraction: 0.6 }).unwrap();
        assert!(lib.entries()[0].position_at > stamped, "a move in the same millisecond still stamps later");
        lib.set_position(&id, Position { chapter: 1, fraction: 0.5 }).unwrap();
        lib.set_archived(&id, true).unwrap();
        lib.add(&prepare(lib.dir(), &file).unwrap()).unwrap();
        assert!(lib.entries()[0].archived > 0, "importing an archived book again leaves it archived");

        let reopened = Library::open(dir.path().join("data")).unwrap();
        assert_eq!(reopened.entries()[0].position, Position { chapter: 1, fraction: 0.5 });
        assert!(reopened.entries()[0].archived > 0, "archiving is kept");
        assert!(reopened.entries()[0].words > 0);
        let mut reopened = reopened;
        reopened.set_archived(&id, false).unwrap();
        let reopened = Library::open(dir.path().join("data")).unwrap();
        assert_eq!(reopened.entries()[0].archived, 0, "unarchiving is kept");
        assert_eq!(reopened.entries()[0].title, "A Small Book");
        assert_eq!(reopened.load(&id).unwrap().chapters.len(), 3);
        assert!((reopened.entries()[0].progress() - 0.5).abs() < 1e-6);

        assert_eq!(reopened.last_opened(), None);
        let mut reopened = reopened;
        reopened.opened(&id).unwrap();
        assert_eq!(Library::open(dir.path().join("data")).unwrap().last_opened().map(|e| &e.id), Some(&id), "the last book opened is kept");
        let other = crate::book::Book { id: BookId("b".repeat(64)), title: "Other".into(), author: None, format: Format::Epub, parser: PARSER, chapters: vec![], source: None };
        reopened.insert(&other).unwrap();
        for _ in 0..3 {
            reopened.opened(&id).unwrap();
        }
        reopened.opened(&other.id).unwrap();
        assert_eq!(reopened.last_opened().map(|e| &e.id), Some(&other.id), "the book opened last wins, however often another was opened in the same second");

        // An article saved twice, the second time from the same address with another fragment.
        let html = crate::article::tests::page();
        let mut fetches = 0;
        let mut fetch = |_: &str| {
            fetches += 1;
            Some(crate::article::tests::PNG.to_vec())
        };
        let saved = prepare_article(lib.dir(), "https://shore.example/2026/tide", &html, &mut fetch).unwrap();
        let again = prepare_article(lib.dir(), "https://shore.example/2026/tide#top", &html, &mut fetch).unwrap();
        assert_eq!((again, fetches), (saved.clone(), 2), "neither the picture nor the icon is fetched again");
        lib.add(&saved).unwrap();
        let article = lib.entry(&saved.id).unwrap();
        assert_eq!((article.format, article.title.as_str(), article.chapters), (Format::Article, "Notes on the tide", 1));
        assert_eq!(fs::read(original_path(lib.dir(), &saved.id, Format::Article)).unwrap(), html.as_bytes(), "the page is kept");
        assert!(lib.dir().join(import::image_dir(&saved.id)).join("1.png").is_file());
        let stored = load(lib.dir(), &saved.id).unwrap();
        assert_eq!(stored.source.as_ref().map(|s| s.url.as_str()), Some("https://shore.example/2026/tide"));
        assert_eq!(open(lib.dir(), &saved.id).unwrap(), (stored, None));

        let leftovers = fs::read_dir(lib.dir()).unwrap().flatten().filter(|e| e.file_name().to_string_lossy().ends_with(".tmp")).count();
        assert_eq!(leftovers, 0);
    }

    #[test]
    fn a_book_added_before_markdown_opens_then_upgrades_in_place_at_its_place() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("small.epub");
        let bytes = crate::epub::tests::sample();
        fs::write(&file, &bytes).unwrap();
        let id = import::book_id(&bytes);
        let data = dir.path().join("data");
        fs::create_dir_all(data.join("books")).unwrap();
        // As the library stored it before: blocks, no original, one chapter fewer than a parse
        // now finds, and the reader two thirds into "Three".
        let old = format!(
            r#"{{"id":"{}","title":"A Small Book","author":null,"format":"Epub","chapters":[
                {{"title":"Chapter Two","blocks":[{{"Paragraph":"The second."}}]}},{{"title":"Three","blocks":[{{"Paragraph":"Third text."}}]}}]}}"#,
            id.0
        );
        fs::write(book_path(&data, &id), &old).unwrap();
        let place = Position { chapter: 1, fraction: 0.66 };
        let entry = format!(
            r#"{{"books":[{{"id":"{}","title":"A Small Book","author":null,"format":"Epub","position":{{"chapter":1,"fraction":0.66}},"added":1,"chapters":2}}]}}"#,
            id.0
        );
        fs::write(data.join("library.json"), entry).unwrap();

        let mut lib = Library::open(&data).unwrap();
        let (book, upgrade) = open(&data, &id).unwrap();
        assert_eq!((book.parser, upgrade), (0, None), "with no original kept it opens as it was stored");
        assert_eq!(book.chapters[1].text, "# Three\n\nThird text.\n");
        assert_eq!(lib.entries()[0].position, place);

        let prepared = prepare(&data, &file).unwrap();
        assert!(prepared.moved.is_some(), "adding the same file again parses it anew");
        lib.add(&prepared).unwrap();
        let entry = &lib.entries()[0];
        assert_eq!((lib.entries().len(), entry.chapters), (1, 3));
        assert_eq!(entry.position, Position { chapter: 2, fraction: 0.66 }, "the place follows \"Three\"");
        assert_eq!(load(&data, &id).unwrap().parser, PARSER);
        assert_eq!(fs::read(original_path(&data, &id, Format::Epub)).unwrap(), bytes, "the file is kept");

        // A later parser: the stored book is stale, and opening it parses the original again.
        fs::write(book_path(&data, &id), &old).unwrap();
        let (book, upgrade) = open(&data, &id).unwrap();
        assert_eq!((book.parser, book.chapters.len()), (PARSER, 3));
        assert!(upgrade.as_ref().is_some_and(|u| u.moved.as_ref().is_some_and(|m| m.len() == 2)));
        assert_eq!(load(&data, &id).unwrap(), book, "and stores what it read");
        let stamped = lib.entries()[0].position_at;
        lib.set_position(&id, Position { chapter: 1, fraction: 0.5 }).unwrap();
        let read = lib.entries()[0].position_at;
        assert!(read > stamped);
        lib.add(&upgrade.unwrap()).unwrap();
        let entry = &lib.entries()[0];
        assert_eq!((entry.position, entry.position_at), (Position { chapter: 2, fraction: 0.5 }, read), "following \"Three\" isn't reading, so no other device moves");

        // Its last chapter's notes are elsewhere now, and a book finished here is finished there.
        let mut entry = entry.clone();
        entry.moved[1].end = 0.9;
        entry.position = Position { chapter: 2, fraction: 1.0 };
        assert_eq!(entry.position_among(2), Position { chapter: 1, fraction: 1.0 });
        entry.moved[1] = Moved { to: 0.8, end: 1.0, ..entry.moved[1] };
        assert_eq!(entry.position_from(Position { chapter: 1, fraction: 1.0 }, 2), Position { chapter: 2, fraction: 1.0 });

        // Parser 2 kept where chapters moved without the share of each that did.
        let index = data.join("library.json");
        let mut json: serde_json::Value = serde_json::from_slice(&fs::read(&index).unwrap()).unwrap();
        for moved in json["books"][0]["moved"].as_array_mut().unwrap() {
            let moved = moved.as_object_mut().unwrap();
            assert!(moved.remove("start").is_some() && moved.remove("end").is_some());
        }
        fs::write(&index, json.to_string()).unwrap();
        assert_eq!(Library::open(&data).unwrap().entries(), lib.entries());

        // A PDF reads the same as it did, so only an EPUB is parsed again.
        let mut last = Book { parser: PARSER - 1, ..book };
        assert!(!last.is_current());
        last.format = Format::Pdf;
        assert!(last.is_current());
    }

    #[test]
    fn a_removed_book_takes_everything_under_its_id_and_comes_back_with_it() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("small.epub");
        fs::write(&file, crate::epub::tests::sample()).unwrap();
        let mut lib = Library::open(dir.path().join("data")).unwrap();
        let other = crate::book::Book { id: BookId("b".repeat(64)), title: "Other".into(), author: None, format: Format::Epub, parser: PARSER, chapters: vec![], source: None };
        lib.insert(&other).unwrap();
        let id = lib.add(&prepare(lib.dir(), &file).unwrap()).unwrap().id.clone();
        lib.set_position(&id, Position { chapter: 1, fraction: 0.5 }).unwrap();
        let highlight = Highlight { chapter: 1, start: 0, end: 4, words: "Some".into(), made: 1 };
        lib.set_highlights(&id, std::slice::from_ref(&highlight)).unwrap();
        fs::create_dir_all(lib.dir().join("covers")).unwrap();
        fs::write(lib.dir().join("covers").join(format!("{}.jpg", id.0)), "jpeg").unwrap();
        let files = |lib: &Library| -> Vec<PathBuf> {
            let mut all = vec![];
            for folder in fs::read_dir(lib.dir()).unwrap().flatten().filter(|f| f.path().is_dir() && f.file_name() != REMOVED) {
                all.extend(fs::read_dir(folder.path()).unwrap().flatten().map(|f| f.path()).filter(|p| p.to_string_lossy().contains(&id.0)));
            }
            all.sort();
            all
        };
        let before = files(&lib);
        assert!(before.len() >= 4, "the book, its original, its cover and its highlights: {before:?}");
        let entries = lib.entries().to_vec();

        let removed = lib.remove(&id).unwrap();
        assert!(files(&lib).is_empty());
        assert_eq!(Library::open(lib.dir()).unwrap().entries().iter().map(|e| &e.id).collect::<Vec<_>>(), [&other.id]);
        assert!(lib.load(&other.id).is_ok(), "the other book is untouched");

        assert!(lib.highlights(&id).is_empty(), "its highlights go with it");

        lib.restore(removed).unwrap();
        assert_eq!(files(&lib), before);
        assert_eq!(lib.highlights(&id), [highlight], "and come back with it");
        assert_eq!(Library::open(lib.dir()).unwrap().entries(), entries, "back in its place, where the reader left it");

        let removed = lib.remove(&id).unwrap();
        lib.forget(removed);
        lib.forget_removed();
        assert!(files(&lib).is_empty() && !lib.dir().join(REMOVED).exists());
    }

    #[test]
    fn a_damaged_index_opens_as_empty() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(dir.path().join("library.json"), "{ not json").unwrap();
        assert!(Library::open(dir.path()).unwrap().entries().is_empty());
    }

    #[test]
    fn a_failed_import_leaves_nothing_behind() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("notes.txt");
        fs::write(&file, "hi").unwrap();
        let lib = Library::open(dir.path().join("data")).unwrap();
        assert!(matches!(prepare(lib.dir(), &file), Err(ImportError::Unsupported(_))));
        assert_eq!(fs::read_dir(lib.dir().join("books")).unwrap().count(), 0);
    }
}
