use serde::{Deserialize, Serialize};

/// Which parser wrote a stored book. A book written by an older one is parsed again from its
/// original file, kept in `originals/`, when there is one. Bump it when a parse would come out
/// meaningfully different.
pub const PARSER: u32 = 3;

/// A book's identity: a hex digest of the imported file's bytes, so importing the same file
/// twice finds the existing book.
#[derive(Clone, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
pub struct BookId(pub String);

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum Format {
    Epub,
    Pdf,
    /// A web page saved by its address: one chapter, with [`Source`] saying where it came from.
    Article,
}

/// Where an article came from, as the page said.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Source {
    /// The address it was saved from.
    pub url: String,
    /// The site's own name, such as "The Atlantic".
    #[serde(default)]
    pub site: Option<String>,
    /// When it was published, as the page wrote it (usually ISO 8601).
    #[serde(default)]
    pub published: Option<String>,
    /// The page's own summary of itself.
    #[serde(default)]
    pub excerpt: Option<String>,
}

/// One imported book, reduced to Markdown the reader reflows. EPUB and PDF both parse into this;
/// nothing downstream knows which it came from except `format`.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Book {
    pub id: BookId,
    pub title: String,
    pub author: Option<String>,
    pub format: Format,
    /// The [`PARSER`] that wrote it: 0 for a book stored before chapters were Markdown.
    #[serde(default)]
    pub parser: u32,
    pub chapters: Vec<Chapter>,
    /// Where an article came from. `None` for a book, and left out of the stored file then. Boxed,
    /// so a book carried around whole by the reading view doesn't grow for it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub source: Option<Box<Source>>,
}

impl Book {
    /// Whether [`PARSER`] would read the book as it is stored. Only EPUBs read differently since 1,
    /// so a PDF from then isn't parsed again.
    pub fn is_current(&self) -> bool {
        self.parser >= if self.format == Format::Epub { PARSER } else { 1 }
    }
}

/// One chapter. A place in it is a byte offset into `text`, on a char boundary.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(from = "Stored")]
pub struct Chapter {
    /// What the contents list calls it, as the book wrote it.
    pub title: Option<String>,
    /// The chapter as Markdown: CommonMark with GFM footnotes. It opens with `# <title>` when the
    /// chapter has a title. Book text that would read as Markdown is escaped (`markdown::escape`).
    /// An image is `![alt](images/<book id>/<n>.<ext> "caption")`, relative to the library; a
    /// link within the book is `#<chapter>:<byte>`.
    pub text: String,
}

impl Chapter {
    /// About what shows on the page: the Markdown without its marks or its links' addresses.
    pub(crate) fn shown(&self) -> String {
        let mut links = self.text.split("](");
        let first = links.next().unwrap_or_default();
        let rest = links.filter_map(|link| link.split_once(')')).map(|(_, text)| text);
        std::iter::once(first).chain(rest).flat_map(str::chars).filter(|c| !matches!(c, '\\' | '[' | '*')).collect()
    }

    /// What the reader calls the chapter at `index`: its title as a reader would set it, else its
    /// first heading, else "Chapter n". A title that is only a number takes the name from the
    /// heading right after it, as in "1 · The Challenge of the Future".
    pub fn label(&self, index: usize) -> String {
        let heading = |line: &str| line.strip_prefix('#').map(|h| plain(h.trim_start_matches('#')));
        let first = self.text.lines().find_map(heading);
        let Some(title) = self.title.as_deref().map(display_title).or(first).filter(|t| !t.is_empty()) else {
            return format!("Chapter {}", index + 1);
        };
        let mut blocks = self.text.lines().filter(|l| !l.trim().is_empty()).map(heading);
        if is_number(&title)
            && blocks.next().flatten().is_some()
            && let Some(name) = blocks.next().flatten().filter(|n| !n.is_empty() && !is_number(n))
        {
            return format!("{title} · {name}");
        }
        title
    }
}

/// A heading's words without the Markdown's escapes and emphasis, set as a reader would.
fn plain(heading: &str) -> String {
    let mut out = String::new();
    let mut chars = heading.chars();
    while let Some(c) = chars.next() {
        match c {
            '\\' => out.extend(chars.next()),
            '*' | '_' => {}
            c => out.push(c),
        }
    }
    display_title(&out)
}

/// Whether a title is only a number, such as "1", "IV" or "Chapter 3", and names nothing.
fn is_number(title: &str) -> bool {
    let words: Vec<&str> = title.split_whitespace().collect();
    let number = match words.as_slice() {
        [n] | [_, n] if words.len() == 1 || ["chapter", "part", "book"].contains(&words[0].to_lowercase().as_str()) => n,
        _ => return false,
    };
    number.chars().all(|c| c.is_ascii_digit()) || number.chars().all(|c| "IVXLCDMivxlcdm".contains(c))
}

/// A chapter as either version of the library wrote it: Markdown, or the blocks of a book stored
/// before chapters were Markdown, which read as the same Markdown.
#[derive(Deserialize)]
struct Stored {
    title: Option<String>,
    #[serde(default)]
    text: Option<String>,
    #[serde(default)]
    blocks: Vec<OldBlock>,
}

#[derive(Deserialize)]
enum OldBlock {
    Heading { level: u8, text: String },
    Paragraph(String),
    Quote(String),
    Break,
}

impl From<Stored> for Chapter {
    fn from(s: Stored) -> Chapter {
        if let Some(text) = s.text {
            return Chapter { title: s.title, text };
        }
        use crate::markdown::{Doc, Inline};
        let mut doc = Doc::default();
        if let Some(title) = &s.title {
            doc.heading(1, &[Inline::text(display_title(title))]);
        }
        let lines = |text: &str| -> Vec<Inline> {
            let mut out = vec![];
            for (i, line) in text.split('\n').enumerate() {
                if i > 0 {
                    out.push(Inline::Break);
                }
                out.push(Inline::text(line));
            }
            out
        };
        for block in s.blocks {
            match block {
                OldBlock::Heading { level, text } => {
                    doc.heading(level.clamp(2, 6), &[Inline::text(text)]);
                }
                OldBlock::Paragraph(text) => {
                    doc.paragraph(&lines(&text));
                }
                OldBlock::Quote(text) => {
                    doc.open_quote();
                    doc.paragraph(&lines(&text));
                    doc.close_quote();
                }
                OldBlock::Break => {
                    doc.rule();
                }
            }
        }
        Chapter { title: s.title, text: doc.finish() }
    }
}

/// Where the reader left off: a chapter, and how far through it as a fraction in `0.0..=1.0`.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Position {
    pub chapter: usize,
    pub fraction: f32,
}

/// Where a chapter of an older parse is in the parse that replaced it.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Moved {
    pub chapter: usize,
    /// How far through that chapter it starts and ends, in `0.0..=1.0`.
    pub from: f32,
    pub to: f32,
    /// The share of the older chapter that is there: a title or notes it began or ended with may
    /// be gone or elsewhere. Parser 2 kept neither, and took all of it to be there.
    #[serde(default)]
    pub start: f32,
    #[serde(default = "whole")]
    pub end: f32,
}

fn whole() -> f32 {
    1.0
}

/// The letters of chapters' [`Chapter::shown`] text, and where in that text each byte of them is.
/// Two parses that divide, space or number a book differently still have the same letters.
#[derive(Default)]
struct Letters {
    text: String,
    at: Vec<usize>,
}

impl Letters {
    fn push(&mut self, shown: &str, base: usize) {
        for (at, c) in shown.char_indices().filter(|(_, c)| c.is_alphabetic()) {
            self.text.push(c);
            self.at.resize(self.text.len(), base + at);
        }
    }

    /// How many bytes of letters come before `at` in the shown text.
    fn before(&self, at: usize) -> usize {
        self.at.partition_point(|letter| *letter < at)
    }
}

/// How many letters are enough to know a passage by.
const LEAD: usize = 64;

/// How many of a chapter's paragraphs to look for it by.
const PARAGRAPHS: usize = 8;

impl Moved {
    /// Where each chapter of `old` is in `new`, by its words.
    pub fn all(old: &Book, new: &Book) -> Vec<Moved> {
        let mut letters = Letters::default();
        let (mut starts, mut length) = (vec![], 0);
        for chapter in &new.chapters {
            let shown = chapter.shown();
            starts.push(length);
            letters.push(&shown, length);
            length += shown.len();
        }
        let place = |letter: usize| letters.at.get(letter).copied().unwrap_or(length);

        let (mut last, mut after) = (0, 0);
        old.chapters
            .iter()
            .map(|chapter| {
                let shown = chapter.shown();
                let mut words = Letters::default();
                words.push(&shown, 0);
                let all = words.text.len();
                let title = shown.lines().next().filter(|line| line.contains('#')).map_or(0, |line| words.before(line.len()));
                let notes = shown.match_indices("\n^").find(|(at, _)| shown[at + 2..].trim_start_matches(|c: char| c.is_ascii_digit()).starts_with("]: "));
                let notes = notes.map_or(all, |(at, _)| words.before(at));
                let paragraphs = || shown.match_indices("\n\n").map(|(at, _)| words.before(at)).filter(|at| (title + 1..notes.saturating_sub(LEAD)).contains(at));

                // With its title if that is still there, else from the words after it.
                let find = |skip: usize, from: usize| {
                    let rest = &words.text[skip..];
                    let lead = rest.char_indices().nth(LEAD).map_or(rest, |(at, _)| &rest[..at]);
                    (!lead.is_empty()).then(|| letters.text[from..].find(lead)).flatten().map(|at| (from + at, skip))
                };
                let first = |from: usize| [find(0, from), find(title, from)].into_iter().flatten().min();
                // Its first words may have had others put back among them, so its later paragraphs too.
                let later = || paragraphs().take(PARAGRAPHS).find_map(|skip| find(skip, after));
                let (from, skip) = first(after).or_else(|| first(last)).or_else(later).unwrap_or((after, title));

                // To its last note if they still follow, else to the end of its prose.
                let ends = |upto: usize| {
                    let rest = &words.text[skip..upto];
                    let tail = rest.char_indices().nth_back(LEAD).map_or(rest, |(at, _)| &rest[at..]);
                    letters.text.get(..from + rest.len()).is_some_and(|text| text.ends_with(tail))
                };
                let upto = if ends(all) { all } else { notes.max(skip) };
                last = from;
                after = letters.text.floor_char_boundary(from + upto - skip);

                let lead = words.at.first().copied().unwrap_or(0);
                let chapter = starts.partition_point(|start| *start <= place(from)).saturating_sub(1);
                let start = starts.get(chapter).copied().unwrap_or(0);
                let new_length = (starts.get(chapter + 1).copied().unwrap_or(length) - start).max(1) as f32;
                let share = |at: usize| (at.saturating_sub(start) as f32 / new_length).min(1.0);
                let old_share = |letter: usize| words.at.get(letter).map_or(1.0, |at| *at as f32 / shown.len() as f32);
                let last_letter = |letters: &Letters, end: usize| letters.at[..end].last().copied().unwrap_or(0);
                Moved {
                    chapter,
                    from: share(if skip == 0 { place(from).saturating_sub(lead) } else { place(from) }),
                    to: share(if upto == all { last_letter(&letters, after) + shown.len() - last_letter(&words, all) } else { place(after) }),
                    start: if skip == 0 { 0.0 } else { old_share(skip) },
                    end: old_share(upto),
                }
            })
            .collect()
    }

    /// Where the chapters `first` moved are once their parse, too, was replaced as `second` says.
    pub fn again(first: &[Moved], second: &[Moved]) -> Vec<Moved> {
        let place = |chapter, fraction| Position { chapter, fraction }.after(second);
        first
            .iter()
            .map(|m| {
                let (from, to) = (place(m.chapter, m.from), place(m.chapter, m.to));
                Moved { chapter: from.chapter, from: from.fraction, to: if to.chapter == from.chapter { to.fraction } else { 1.0 }, ..*m }
            })
            .collect()
    }
}

impl Position {
    /// The place in the parse the chapters were `moved` to.
    pub fn after(self, moved: &[Moved]) -> Position {
        moved.get(self.chapter).map_or(self, |m| {
            let through = if m.end > m.start { ((self.fraction - m.start) / (m.end - m.start)).clamp(0.0, 1.0) } else { 0.0 };
            Position { chapter: m.chapter, fraction: m.from + through * (m.to - m.from) }
        })
    }

    /// The place in the parse the chapters were `moved` from: [`Position::after`] the other way.
    pub fn before(self, moved: &[Moved]) -> Position {
        let next = moved.partition_point(|m| (m.chapter, m.from) <= (self.chapter, self.fraction));
        let Some((chapter, m)) = next.checked_sub(1).map(|at| (at, moved[at])) else { return Position::default() };
        let whole = m.chapter < self.chapter || m.to <= m.from;
        let through = if whole { 1.0 } else { ((self.fraction - m.from) / (m.to - m.from)).min(1.0) };
        Position { chapter, fraction: m.start + through * (m.end - m.start) }
    }
}

/// The short words a title keeps in lower case after its first word.
const MINOR: [&str; 15] = ["a", "an", "the", "and", "but", "or", "nor", "for", "of", "in", "on", "at", "to", "by", "as"];

/// A chapter title as a reader would set it: "CHAPTER I." becomes "Chapter I", "THE IDEOLOGY OF
/// COMPETITION" becomes "The Ideology of Competition", and roman numerals stay in capitals.
pub fn display_title(raw: &str) -> String {
    let t = raw.trim().trim_end_matches('.').trim();
    let letters: Vec<char> = t.chars().filter(|c| c.is_alphabetic()).collect();
    let upper = letters.iter().filter(|c| c.is_uppercase()).count();
    let shouting = letters.len() > 3 && upper * 4 >= letters.len() * 3;
    if !shouting {
        return t.to_string();
    }
    t.split(' ')
        .enumerate()
        .map(|(i, w)| {
            let roman = !w.is_empty() && w.chars().all(|c| matches!(c, 'I' | 'V' | 'X' | 'L' | 'C' | 'D' | 'M' | '.' | ','));
            if roman || w.chars().any(char::is_lowercase) {
                return w.to_string();
            }
            if let Some(numeral) = w.strip_prefix("CHAPTER").filter(|n| !n.is_empty() && n.chars().all(|c| "IVXLCDM.".contains(c))) {
                return format!("Chapter {numeral}");
            }
            if i > 0 && MINOR.contains(&w.to_lowercase().as_str()) {
                return w.to_lowercase();
            }
            let mut cs = w.chars();
            match cs.next() {
                Some(first) => first.to_uppercase().chain(cs.flat_map(char::to_lowercase)).collect(),
                None => String::new(),
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_book_stored_as_blocks_reads_as_markdown() {
        let old = r##"{"id":"ab","title":"T","author":null,"format":"Epub","chapters":[
            {"title":"CHAPTER I.","blocks":[{"Paragraph":"It is *so*\nsaid she."},{"Heading":{"level":1,"text":"# Part"}},"Break",{"Quote":"1. A line"}]},
            {"title":null,"blocks":[{"Paragraph":"Two"}]}]}"##;
        let book: Book = serde_json::from_str(old).unwrap();
        assert_eq!(book.parser, 0);
        assert_eq!(book.chapters.len(), 2, "the same chapters, so a saved place still points at the same one");
        assert_eq!(book.chapters[0].title.as_deref(), Some("CHAPTER I."));
        assert_eq!(book.chapters[0].text, "# Chapter I\n\nIt is \\*so\\*\\\nsaid she.\n\n## \\# Part\n\n* * *\n\n> 1\\. A line\n");
        assert_eq!(book.chapters[1].text, "Two\n");
        let again: Book = serde_json::from_str(&serde_json::to_string(&book).unwrap()).unwrap();
        assert_eq!(again, book, "and is stored as Markdown from then on");
    }

    #[test]
    fn a_chapter_titled_only_by_its_number_is_labelled_with_its_name() {
        let chapter = |title: Option<&str>, text: &str| Chapter { title: title.map(str::to_owned), text: text.to_owned() };
        let numbered = chapter(Some("1"), "# 1\n\n## THE CHALLENGE OF THE FUTURE\n\nWHENEVER I INTERVIEW someone.\n");
        assert_eq!(numbered.label(2), "1 · The Challenge of the Future");
        let escaped = chapter(Some("IV"), "# IV\n\n## Party Like It’s 1999\\!\n\nText.\n");
        assert_eq!(escaped.label(0), "IV · Party Like It’s 1999!");
        assert_eq!(chapter(Some("Chapter 3"), "# Chapter 3\n\nIt was a truth.\n").label(2), "Chapter 3", "no name follows the number");
        assert_eq!(chapter(Some("7"), "# 7\n\nText.\n\n## A Later Section\n").label(0), "7", "a heading further on is not the name");
        assert_eq!(chapter(Some("Economy"), "# Economy\n\n## Notes\n").label(0), "Economy", "a named chapter keeps its name");
        assert_eq!(chapter(Some("CHAPTER I."), "# Chapter I\n\nText.\n").label(0), "Chapter I");
        assert_eq!(chapter(Some("CHAPTERXXVII."), "# ChapterXXVII\n\nText.\n").label(0), "Chapter XXVII");
        assert_eq!(chapter(None, "![A map](images/x/1.png)\n\n# SUPERINTELLIGENCE\n\nText.\n").label(0), "Superintelligence", "a heading after a picture still titles it");
        assert_eq!(chapter(None, "# THE END OF THE WORLD\n\nText.\n").label(4), "The End of the World", "the first heading when the contents gave no title");
        assert_eq!(chapter(None, "Text.\n").label(4), "Chapter 5");
    }

    #[test]
    fn a_place_follows_its_words_when_the_chapters_change() {
        let book = |chapters: &[&str]| Book {
            id: BookId("ab".into()),
            title: "T".into(),
            author: None,
            format: Format::Epub,
            parser: PARSER,
            chapters: chapters.iter().map(|text| Chapter { title: None, text: (*text).into() }).collect(),
            source: None,
        };
        let at = |chapter, fraction| Position { chapter, fraction };
        let old = book(&["# Act One\n\nAway.\n", "[Scene](#7.a) Two.\n", "# Act Two\n\nHome.\n"]);
        let new = book(&["A cover.\n", "# Act One\n\nAway.\n\n[Scene](#1.a) Two.\n\nLost words.\n", "# Act Two\n\nHome.\n"]);
        let moved = Moved::all(&old, &new);
        assert_eq!(at(2, 0.5).after(&moved), at(2, 0.5), "a chapter that only shifted keeps its share");
        let folded = at(1, 0.0).after(&moved);
        assert_eq!(folded.chapter, 1, "folded into the chapter before it");
        assert_eq!(folded.fraction, 18.0 / 42.0, "at its own words, whatever its link points to");
        for (chapter, fraction) in [(0, 0.0), (0, 0.5), (1, 0.25), (1, 0.9), (2, 0.0), (2, 1.0)] {
            let back = at(chapter, fraction).after(&moved).before(&moved);
            assert!(back.chapter == chapter && (back.fraction - fraction).abs() < 1e-4, "{chapter} {fraction} came back as {back:?}");
        }
        assert_eq!(at(0, 0.5).before(&moved), at(0, 0.0), "words no older chapter had, before them all");
        assert_eq!(at(1, 0.95).before(&moved), at(1, 1.0), "and after one");
        assert_eq!(Moved::all(&old, &old), [0, 1, 2].map(|chapter| Moved { chapter, from: 0.0, to: 1.0, start: 0.0, end: 1.0 }));

        // A list of page numbers cut the book mid-word, titled each piece and gave each its notes.
        let pages = book(&[
            "# Act One\n\nAway to the wo",
            "# Act TwoPages[Pg 1]\n\nods[^1] we went.\n\n[^1]: By coach.\n",
            "# Act TwoPages[Pg 1][Pg 2]\n\nNight fell[^1].\n\n[^1]: Early.\n",
            "# Act Two\n\nHome.\n",
        ]);
        let acts = book(&["# Act One\n\nAway to the woods[^1] we went.\n\nNight fell[^2].\n\n[^1]: By coach.\n\n[^2]: Early.\n", "# Act Two\n\nHome.\n"]);
        let moved = Moved::all(&pages, &acts);
        let off = |book: &Book, at: Position, word: &str| {
            let shown = book.chapters[at.chapter].shown();
            (at.fraction * shown.len() as f32 - shown.find(word).expect("in that chapter") as f32).abs()
        };
        for (chapter, word) in [(1, "we went"), (2, "Night"), (2, "fell"), (3, "Home")] {
            let shown = pages.chapters[chapter].shown();
            let there = at(chapter, shown.find(word).unwrap() as f32 / shown.len() as f32).after(&moved);
            assert!(off(&acts, there, word) < 4.0, "{word}: {there:?}");
            let back = there.before(&moved);
            assert!(back.chapter == chapter && off(&pages, back, word) < 4.0, "{word} came back as {back:?}");
        }
        assert_eq!(at(2, 0.0).after(&moved).chapter, 0, "a title that is gone is where its words are");

        // Paragraphs an older parse took for notes are back among those it left.
        let long = "This paragraph was always prose, and has letters enough to be known by them wherever it is.";
        let taken = book(&["# One\n\nIt began.\n", &format!("# Two\n\nShort.\n\n{long}\n\n[^1]: Taken.\n")]);
        let whole = book(&["# One\n\nIt began.\n", &format!("# Two\n\nShort.\n\nTaken[^1] back.\n\n{long}\n\n[^1]: A note.\n")]);
        let restored = Moved::all(&taken, &whole);
        for word in ["Two", "always", "wherever"] {
            let shown = taken.chapters[1].shown();
            let there = at(1, shown.find(word).unwrap() as f32 / shown.len() as f32).after(&restored);
            assert!(there.chapter == 1 && (word == "Two" || off(&whole, there, word) < 4.0), "{word}: {there:?}");
        }

        // Read again twice, a place in the first parse is where one reading would have put it.
        let covered = book(&["A cover.\n", &acts.chapters[0].text, &acts.chapters[1].text]);
        assert_eq!(Moved::again(&moved, &Moved::all(&acts, &covered)), Moved::all(&pages, &covered));
    }
}
