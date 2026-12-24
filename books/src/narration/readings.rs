//! A bounded, longest-first dictionary. Only complete printed terms match. In
//! particular, never replace "Ann" inside "Anne", a URL, or a compound name.
use std::collections::HashMap;

use super::{LIMIT, Word, core, cost, unquoted};

pub(super) struct Readings<'a> {
    terms: HashMap<String, &'a str>,
    longest: usize,
}

fn key(text: &str) -> String {
    text.to_lowercase().replace('’', "'")
}

impl<'a> Readings<'a> {
    pub fn new(entries: &'a HashMap<String, String>) -> Self {
        let mut terms = HashMap::new();
        let mut longest = 0;
        for (term, sound) in entries {
            let sound = sound.trim();
            let words: Vec<_> = term.split_whitespace().collect();
            if !(1..=8).contains(&words.len())
                || !term.contains(char::is_alphanumeric)
                || !sound.contains(char::is_alphanumeric)
                || sound.contains(char::is_control)
                || cost(sound) > LIMIT
            {
                continue;
            }
            longest = longest.max(words.len());
            terms.insert(key(&words.join(" ")), sound);
        }
        Self { terms, longest }
    }

    /// A dialogue interruption can touch both the quoted word and the
    /// speaker's name. Split at em dashes after URLs have been dropped.
    /// Adjacent spans stay adjacent in the spoken line. Keep hyphenated
    /// names, numeric ranges and tokens with hidden source characters whole.
    pub fn separate_interruptions(&self, words: Vec<Word>) -> Vec<Word> {
        if self.longest == 0 || !words.iter().any(|w| w.text.contains('—')) {
            return words;
        }
        let mut result = Vec::with_capacity(words.len());
        for word in words {
            if !word.text.contains('—')
                || !word.text.contains(char::is_alphabetic)
                || word.text.encode_utf16().count() != word.source.len()
            {
                result.push(word);
                continue;
            }
            let mut start = word.source.start;
            for part in word.text.split_inclusive('—') {
                let end = start + part.encode_utf16().count();
                result.push(Word {
                    text: part.to_owned(),
                    source: start..end,
                });
                start = end;
            }
        }
        result
    }

    pub fn lookup(&self, words: &[Word]) -> (usize, Option<String>) {
        if self.longest == 0 {
            return (1, None);
        }
        let first = &words[0].text;
        let prefix = &first[..first.len() - unquoted(first).len()];
        let mut term = String::new();
        let mut found = (1, None);
        for (i, word) in words.iter().take(self.longest).enumerate() {
            let raw = if i == 0 { unquoted(first) } else { &word.text };
            let body = core(raw.trim_end_matches('—')).trim_end_matches(['—', '–']);
            if body.is_empty() || !raw.starts_with(body) {
                break;
            }
            if i > 0 {
                term.push(' ');
            }
            term.push_str(body);
            let folded = key(&term);
            let tail = &raw[body.len()..];
            // A reader can spell out a dotted initialism exactly as printed.
            // Keep its terminal stop until the sentence analysis is available.
            let dotted = || {
                tail.starts_with('.')
                    .then(|| self.terms.get(&format!("{folded}.")))
                    .flatten()
            };
            let (sound, suffix) = if let Some(sound) = dotted().or_else(|| self.terms.get(&folded))
            {
                (Some(sound), tail)
            } else if let Some(stem) = folded.strip_suffix("'s") {
                let at = body.char_indices().rev().nth(1).map_or(0, |(at, _)| at);
                (self.terms.get(stem), &raw[at..])
            } else {
                (None, "")
            };
            if let Some(sound) = sound {
                let reading = format!("{prefix}{sound}{suffix}");
                if cost(&reading) <= LIMIT {
                    found = (i + 1, Some(reading));
                }
            }
            // A closing quote or a stop also closes a multiword match.
            if body.len() != raw.len() {
                break;
            }
        }
        found
    }
}
