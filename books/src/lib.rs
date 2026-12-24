//! Everything Inkling knows about books without a screen: an EPUB, a text PDF or a web article
//! parsed into one [`Book`], and the library that keeps books on disk.
//! No UI framework here, so it tests on its own.

pub mod article;
pub mod book;
pub(crate) mod epub;
pub mod highlights;
pub mod import;
pub mod library;
mod markdown;
pub mod narration;
mod pdf;
pub mod search;

pub use book::{Book, BookId, Chapter, Format, Moved, PARSER, Position, Source, display_title};
pub use highlights::{Highlight, Marks};
pub use import::ImportError;
pub use library::{Entry, Library, Prepared, Removed, load, prepare, prepare_article};
