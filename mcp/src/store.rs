use inkling_books::{Book, BookId, Entry, Highlight, Library};
use inkling_core::store::Paths;
use inkling_core::{Document, Documents, Settings};
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

/// What the tools read. On the Mac it is the app's data folder; on the server it will be the
/// database the devices sync to.
pub trait Store {
    /// Newest first, with each book's reading position.
    fn books(&self) -> io::Result<Vec<Entry>>;
    /// The book an agent named, only when the library lists it.
    fn book(&self, id: &BookId) -> io::Result<Book>;
    /// The book of an entry [`Store::books`] gave, without looking it up again.
    fn listed(&self, entry: &Entry) -> io::Result<Book>;
    /// Each book's highlights, in reading order.
    fn highlights(&self, ids: &[&BookId]) -> io::Result<Vec<Vec<Highlight>>>;
    /// The writer's documents, the one changed last first.
    fn documents(&self) -> io::Result<Vec<Document>>;
    fn document(&self, id: &str) -> io::Result<String>;
    /// The document that was open last.
    fn draft(&self) -> io::Result<String>;
}

/// The data folder the app writes. It is read afresh on every call, so a book added or a page
/// turned in the app shows at once, and it is never written.
pub struct Folder {
    paths: Paths,
}

impl Folder {
    pub fn new(dir: &Path) -> Self {
        Folder { paths: Paths { dir: dir.to_path_buf() } }
    }

    /// The Mac app's folder: `INKLING_DATA_DIR` when set, else Application Support.
    pub fn mac() -> Self {
        Folder { paths: Paths::mac() }
    }

    pub fn dir(&self) -> &Path {
        &self.paths.dir
    }

    /// The file of the document that was open last. Until the app has moved `draft.md` into
    /// `documents/`, that draft.
    fn draft_file(&self) -> PathBuf {
        let documents = Documents::new(&self.paths);
        match documents.last_open(Settings::load(&self.paths).document.as_deref()) {
            Some(id) => documents.path(&id),
            None => self.paths.dir.join("draft.md"),
        }
    }

    fn library_dir(&self) -> PathBuf {
        self.paths.dir.join("library")
    }

    fn library(&self) -> io::Result<Library> {
        let dir = self.library_dir();
        if !dir.is_dir() {
            return Err(io::Error::new(io::ErrorKind::NotFound, "Inkling has no library here yet."));
        }
        Library::open(dir)
    }
}

impl Store for Folder {
    fn books(&self) -> io::Result<Vec<Entry>> {
        match self.library() {
            Ok(library) => Ok(library.entries().to_vec()),
            Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(Vec::new()),
            Err(e) => Err(e),
        }
    }

    fn book(&self, id: &BookId) -> io::Result<Book> {
        let library = self.library()?;
        if library.entry(id).is_none() {
            return Err(io::Error::new(io::ErrorKind::NotFound, format!("No book in the library has the id {}.", id.0)));
        }
        library.load(id)
    }

    fn listed(&self, entry: &Entry) -> io::Result<Book> {
        inkling_books::load(&self.library_dir(), &entry.id)
    }

    fn highlights(&self, ids: &[&BookId]) -> io::Result<Vec<Vec<Highlight>>> {
        let library = self.library()?;
        Ok(ids.iter().map(|id| library.highlights(id)).collect())
    }

    fn documents(&self) -> io::Result<Vec<Document>> {
        Ok(Documents::new(&self.paths).list())
    }

    fn document(&self, id: &str) -> io::Result<String> {
        let documents = Documents::new(&self.paths);
        // Only a direct file name under `documents/` (matching `Documents::list`), never traversal.
        let safe = !id.is_empty() && !id.starts_with('.') && !id.contains(['/', '\\', '\0']);
        if !safe || !documents.path(id).is_file() {
            return Err(io::Error::new(io::ErrorKind::NotFound, format!("No document has the id {id}.")));
        }
        documents.read(id)
    }

    fn draft(&self) -> io::Result<String> {
        match fs::read_to_string(self.draft_file()) {
            Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(String::new()),
            read => read,
        }
    }
}
