//! The passages a reader highlighted, kept per book in `highlights/<id>.json`, apart from the
//! book's text: a new parse of the book leaves them alone, and sync can send the file as it is.
//! A highlight is found again by its words when the chapter's text has moved under it.

use std::fs;
use std::io;
use std::ops::Range;
use std::path::{Path, PathBuf};

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::book::BookId;
use crate::library::write_atomic;
use crate::markdown::{Inline, Style, inline};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Highlight {
    /// Counted from 0.
    pub chapter: usize,
    /// Where the passage starts and ends in the chapter's Markdown, in bytes.
    pub start: usize,
    pub end: usize,
    /// The passage as the reader saw it, its paragraphs on lines of their own.
    pub words: String,
    /// When it was made, in milliseconds since the Unix epoch.
    pub made: u64,
}

/// A highlight the reader took away. It outlives the highlight, or a sync with a device that still
/// has it would bring it back.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Removed {
    /// [`Highlight::id`], and not its words: they were taken away.
    pub id: String,
    /// When, in milliseconds since the Unix epoch.
    pub at: u64,
}

/// A book's highlights and the ones taken away, as this device or the server has them.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Marks {
    pub highlights: Vec<Highlight>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub removed: Vec<Removed>,
}

impl Marks {
    /// Joins two copies: the latest of making and taking away wins for each passage. In any order
    /// and any number of times it gives the same marks, so devices that sync end up alike. A mark
    /// one copy merely lacks is kept, so an emptied server takes nothing away.
    pub fn merge(self, other: Marks, book: &BookId) -> Marks {
        let mut removed: BTreeMap<String, u64> = BTreeMap::new();
        for r in self.removed.into_iter().chain(other.removed) {
            let at = removed.entry(r.id).or_default();
            *at = r.at.max(*at);
        }
        let mut kept: BTreeMap<String, Highlight> = BTreeMap::new();
        for h in self.highlights.into_iter().chain(other.highlights) {
            let id = h.id(book);
            if removed.get(&id).is_some_and(|at| *at >= h.made) || kept.get(&id).is_some_and(|k| k.made >= h.made) {
                continue;
            }
            kept.insert(id, h);
        }
        let mut highlights: Vec<Highlight> = kept.into_values().collect();
        highlights.sort_by_key(|h| (h.chapter, h.start, h.made));
        Marks { highlights, removed: removed.into_iter().map(|(id, at)| Removed { id, at }).collect() }
    }

    /// What the reader did at `now`: took `gone` away, then made `new`. Each is later than what
    /// it replaces, even when another device's clock is ahead.
    pub fn edit(self, new: Vec<Highlight>, gone: &[Highlight], book: &BookId, now: u64) -> Marks {
        let made = |id: &str| self.highlights.iter().filter(|h| h.id(book) == id).map(|h| h.made).max().unwrap_or(0);
        let removed = gone.iter().map(|h| h.id(book)).map(|id| Removed { at: now.max(made(&id)), id }).collect();
        let after = self.merge(Marks { highlights: vec![], removed }, book);
        let highlights = new
            .into_iter()
            .map(|h| {
                let id = h.id(book);
                let taken = after.removed.iter().find(|r| r.id == id).map_or(0, |r| r.at + 1);
                Highlight { made: h.made.max(taken), ..h }
            })
            .collect();
        after.merge(Marks { highlights, removed: vec![] }, book)
    }
}

fn path(dir: &Path, id: &BookId) -> PathBuf {
    dir.join("highlights").join(format!("{}.json", id.0))
}

/// A book's marks, highlights in reading order. A missing or damaged file reads as none.
pub fn load(dir: &Path, id: &BookId) -> Marks {
    let mut marks = fs::read(path(dir, id)).ok().and_then(|b| serde_json::from_slice::<Marks>(&b).ok()).unwrap_or_default();
    marks.highlights.sort_by_key(|h| (h.chapter, h.start, h.made));
    marks
}

pub fn save(dir: &Path, id: &BookId, marks: &Marks) -> io::Result<()> {
    fs::create_dir_all(dir.join("highlights"))?;
    write_atomic(&path(dir, id), &serde_json::to_vec_pretty(marks).map_err(io::Error::other)?)
}

impl Highlight {
    /// Names the passage the same on every device and on the server, which makes it the same way in
    /// `server/src/highlights.ts`. When it was made is not part of it.
    pub fn id(&self, book: &BookId) -> String {
        let digest = Sha256::digest(format!("{}\n{}\n{}\n{}\n{}", book.0, self.chapter, self.start, self.end, self.words));
        digest.iter().map(|b| format!("{b:02x}")).collect()
    }

    /// Where the passage is in a chapter as the reader sees it. `text` is the chapter's text as
    /// drawn and `source[i]` the Markdown byte that draws byte `i` of it, with one more entry for
    /// the end, never decreasing. The stored place while its words are still there; else the place of its words
    /// nearest to it, after a new parse moved them; else `None`, and it isn't drawn.
    pub fn locate(&self, text: &str, source: &[usize]) -> Option<Range<usize>> {
        if self.words.is_empty() || source.len() != text.len() + 1 {
            return None;
        }
        let at = |byte: usize| source.partition_point(|s| *s < byte).min(text.len());
        let stored = at(self.start)..at(self.end);
        if text.get(stored.clone()) == Some(self.words.as_str()) {
            return Some(stored);
        }
        text.match_indices(&self.words).map(|(i, _)| i..i + self.words.len()).min_by_key(|r| source[r.start].abs_diff(self.start))
    }
}

/// A run of a quoted paragraph and whether it is set in italics and bold.
pub type Run = (String, bool, bool);

/// A passage as a Markdown block quote for the writer's document, keeping its italics and bold,
/// with "— Author, *Title*" under it.
pub fn quote(paragraphs: &[Vec<Run>], author: Option<&str>, title: &str) -> String {
    let line = |runs: &[Run]| inline(&runs.iter().map(|(t, em, strong)| Inline::Text(t.clone(), Style { em: *em, strong: *strong })).collect::<Vec<_>>());
    let mut by = vec![Inline::text("— ")];
    if let Some(author) = author.filter(|a| !a.trim().is_empty()) {
        by.push(Inline::text(format!("{author}, ")));
    }
    by.push(Inline::Text(title.to_string(), Style { em: true, strong: false }));
    let mut blocks: Vec<String> = paragraphs.iter().map(|p| line(p)).filter(|p| !p.is_empty()).collect();
    blocks.push(inline(&by));
    blocks.iter().map(|b| b.lines().map(|l| format!("> {l}")).collect::<Vec<_>>().join("\n")).collect::<Vec<_>>().join("\n>\n")
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    fn at(start: usize, words: &str) -> Highlight {
        Highlight { chapter: 0, start, end: start + words.len(), words: words.into(), made: 1 }
    }

    /// Drawn text that is its own Markdown, as plain prose is, starting `from` bytes in.
    fn plain(text: &str, from: usize) -> Vec<usize> {
        (0..=text.len()).map(|i| from + i).collect()
    }

    proptest! {
        /// A highlight is drawn where it was made, and after a new parse put other text before
        /// its words, where they went; once its words are gone it isn't drawn.
        #[test]
        fn a_highlight_follows_its_words(before in "[a-z ]{0,40}", words in "[A-Z][a-z]{2,8}( [a-z]{1,8}){0,3}", after in "[a-z ]{0,40}", moved in "[a-z .]{0,60}") {
            let text = format!("{before}{words}{after}");
            let h = at(5 + before.len(), &words);
            prop_assert_eq!(h.locate(&text, &plain(&text, 5)), Some(before.len()..before.len() + words.len()));

            let reparsed = format!("{moved}{before}{words}{after}");
            let found = h.locate(&reparsed, &plain(&reparsed, 0)).expect("the words are still there");
            prop_assert_eq!(&reparsed[found], words.as_str());

            let gone = format!("{before}{after}");
            prop_assert_eq!(h.locate(&gone, &plain(&gone, 0)), None);
        }
    }

    fn some_marks() -> impl Strategy<Value = Marks> {
        let made = proptest::collection::vec((0..4usize, 0..6u64), 0..6);
        let gone = proptest::collection::vec((0..4usize, 0..6u64), 0..4);
        (made, gone).prop_map(|(made, gone)| Marks {
            highlights: made.into_iter().map(|(start, made)| Highlight { made, ..at(start, "Tide") }).collect(),
            removed: gone.into_iter().map(|(start, at_)| Removed { id: at(start, "Tide").id(&book()), at: at_ }).collect(),
        })
    }

    fn book() -> BookId {
        BookId("a".repeat(64))
    }

    proptest! {
        /// Devices that sync in any order, and again, end up with the same marks.
        #[test]
        fn marks_join_the_same_in_any_order(a in some_marks(), b in some_marks(), c in some_marks()) {
            let join = |x: &Marks, y: &Marks| x.clone().merge(y.clone(), &book());
            prop_assert_eq!(join(&a, &b), join(&b, &a));
            prop_assert_eq!(join(&join(&a, &b), &c), join(&a, &join(&b, &c)));
            let ab = join(&a, &b);
            prop_assert_eq!(join(&ab, &b), ab);
        }

        /// Whatever is there and whatever the clock says, what the reader takes away goes, what they
        /// make stays, and nothing else changes, also once an older copy is joined to it.
        #[test]
        fn an_edit_does_what_the_reader_did_and_no_more(before in some_marks(), new in 0..4usize, gone in 0..4usize, now in 0..6u64) {
            let before = before.merge(Marks::default(), &book());
            let starts = |m: &Marks| m.highlights.iter().map(|h| h.start).collect::<Vec<_>>();
            let after = before.clone().edit(vec![Highlight { made: now, ..at(new, "Tide") }], &[at(gone, "Tide")], &book(), now);
            let mut expected = starts(&before);
            expected.retain(|s| *s != gone && *s != new);
            expected.push(new);
            expected.sort_unstable();
            prop_assert_eq!(starts(&after), expected);
            prop_assert_eq!(after.clone().merge(before, &book()), after);
        }
    }

    #[test]
    fn a_passage_has_the_id_the_server_gives_it() {
        let tide = Highlight { end: 19, ..at(2, "Notes on the tide") };
        assert_eq!(tide.id(&BookId("ef".repeat(32))), "a830a3775c746ec27fb3c526b42172887efe3aedfa7b24525514471e48b13f2f", "as in `server/test/highlights.test.ts`");
    }

    #[test]
    fn of_two_copies_of_its_words_it_takes_the_one_nearest_where_it_was() {
        let text = "Simplicity. Then much later, simplicity again: Simplicity.";
        let h = at(48, "Simplicity");
        assert_eq!(h.locate(text, &plain(text, 3)), Some(47..57));
    }

    #[test]
    fn highlights_are_kept_per_book_in_reading_order() {
        let dir = tempfile::tempdir().unwrap();
        let id = BookId("a".repeat(64));
        assert_eq!(load(dir.path(), &id), Marks::default());
        let later = Highlight { chapter: 2, ..at(0, "Later") };
        save(dir.path(), &id, &Marks { highlights: vec![later.clone(), at(9, "Earlier")], removed: vec![] }).unwrap();
        assert_eq!(load(dir.path(), &id).highlights, vec![at(9, "Earlier"), later]);
        assert_eq!(load(dir.path(), &BookId("b".repeat(64))), Marks::default(), "another book has none");
    }

    #[test]
    fn a_quote_keeps_its_italics_and_names_its_book() {
        let passage = vec![
            vec![("I went to the woods because I wished to live ".into(), false, false), ("deliberately".into(), true, false), (", for $5 *a day*.".into(), false, false)],
            vec![("Simplicity, simplicity, simplicity!".into(), false, false)],
        ];
        assert_eq!(
            quote(&passage, Some("Henry David Thoreau"), "Walden"),
            "> I went to the woods because I wished to live *deliberately*, for \\$5 \\*a day\\*.\n>\n> Simplicity, simplicity, simplicity!\n>\n> — Henry David Thoreau, *Walden*"
        );
        assert_eq!(quote(&passage[1..], None, "Walden"), "> Simplicity, simplicity, simplicity!\n>\n> — *Walden*");
    }
}
