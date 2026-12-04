//! Find: every place a query occurs in a text, ignoring case.
//!
//! Each character is compared by its first lowercase character, so a match never changes length
//! between the text and what it is compared as, and every range is on char boundaries.

use std::ops::Range;

/// Every place `query` occurs in `text`, ignoring case, in order and not overlapping. An empty
/// query finds nothing.
pub fn find_all(text: &str, query: &str) -> Vec<Range<usize>> {
    if query.is_empty() {
        return vec![];
    }
    if ascii_ci_safe(text, query) {
        return find_all_ascii(text.as_bytes(), query.as_bytes());
    }
    let query: Vec<char> = query.chars().map(fold).collect();
    let chars: Vec<(usize, char)> = text.char_indices().map(|(at, c)| (at, fold(c))).collect();
    let mut found = vec![];
    let mut i = 0;
    while i + query.len() <= chars.len() {
        if chars[i..i + query.len()].iter().zip(&query).all(|((_, a), b)| a == b) {
            let end = chars.get(i + query.len()).map_or(text.len(), |(at, _)| *at);
            found.push(chars[i].0..end);
            i += query.len();
        } else {
            i += 1;
        }
    }
    found
}

/// Whether `query` occurs in `text`, ignoring case. An empty query is in every text.
pub fn contains(text: &str, query: &str) -> bool {
    if query.is_empty() {
        return true;
    }
    if ascii_ci_safe(text, query) {
        return find_ascii_at(text.as_bytes(), query.as_bytes(), 0).is_some();
    }
    let query: Vec<char> = query.chars().map(fold).collect();
    let chars: Vec<char> = text.chars().map(fold).collect();
    chars.windows(query.len()).any(|w| w == query.as_slice())
}

/// Only U+0130 (`İ` -> `i`) and U+212A (`K` -> `k`) are non-ASCII characters whose lowercase folds
/// to ASCII. When the query is ASCII and neither can match, raw UTF-8 byte scanning is exact.
fn ascii_ci_safe(text: &str, query: &str) -> bool {
    if !query.is_ascii() {
        return false;
    }
    if text.is_ascii() {
        return true;
    }
    let qb = query.as_bytes();
    let has_i = qb.iter().any(|&b| b == b'i' || b == b'I');
    let has_k = qb.iter().any(|&b| b == b'k' || b == b'K');
    (!has_i || !text.contains('\u{0130}')) && (!has_k || !text.contains('\u{212A}'))
}

fn find_all_ascii(hay: &[u8], needle: &[u8]) -> Vec<Range<usize>> {
    let mut found = vec![];
    let mut i = 0;
    while let Some(at) = find_ascii_at(hay, needle, i) {
        found.push(at..at + needle.len());
        i = at + needle.len();
    }
    found
}

fn find_ascii_at(hay: &[u8], needle: &[u8], from: usize) -> Option<usize> {
    let n = needle.len();
    if from + n > hay.len() {
        return None;
    }
    let first = needle[0].to_ascii_lowercase();
    let last = hay.len() - n;
    let mut i = from;
    if first.is_ascii_lowercase() {
        while i <= last {
            if (hay[i] | 0x20) == first && hay[i + 1..i + n].eq_ignore_ascii_case(&needle[1..]) {
                return Some(i);
            }
            i += 1;
        }
    } else {
        while i <= last {
            if hay[i] == first && hay[i + 1..i + n].eq_ignore_ascii_case(&needle[1..]) {
                return Some(i);
            }
            i += 1;
        }
    }
    None
}

fn fold(c: char) -> char {
    c.to_lowercase().next().unwrap_or(c)
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    proptest! {
        /// Against a plain search over the lowercased text, on text whose lowercase keeps every
        /// byte where it was: the same matches, each on char boundaries.
        #[test]
        fn finds_what_a_lowercase_search_finds(text in "[a-cA-CéÉ ]{0,40}", query in "[a-cA-CéÉ]{1,3}") {
            let (lower, needle) = (text.to_lowercase(), query.to_lowercase());
            let mut expected = vec![];
            let mut from = 0;
            while let Some(at) = lower[from..].find(&needle) {
                expected.push(from + at..from + at + needle.len());
                from += at + needle.len();
            }
            prop_assert_eq!(find_all(&text, &query), expected);
        }
    }

    #[test]
    fn a_letter_whose_lowercase_is_longer_still_matches_in_place() {
        let text = "İstanbul and istanbul";
        let found = find_all(text, "istanbul");
        assert_eq!(found.iter().map(|r| &text[r.clone()]).collect::<Vec<_>>(), ["İstanbul", "istanbul"]);
        assert!(contains("Walden; or, Life in the Woods", "WOODS"));
        assert!(find_all("anything", "").is_empty());
    }
}
