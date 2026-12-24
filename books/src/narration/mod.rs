//! Turn a bounded excerpt into English utterances without losing the connection to the page.
//! All positions use TextKit's UTF-16 units. A spoken expansion, e.g. “five dollars”, points
//! back to the single printed token “$5”.

use std::{collections::HashMap, ops::Range};

use unicode_segmentation::UnicodeSegmentation;

mod numbers;
pub mod performance;
mod readings;
#[cfg(test)]
mod tests;

#[derive(Debug)]
pub struct Phrase {
    pub spoken: String,
    pub spans: Vec<Span>,
}

#[derive(Clone, Debug)]
pub struct Span {
    pub source: Range<usize>,
    pub spoken: Range<usize>,
}

struct Word {
    text: String,
    source: Range<usize>,
}

const LIMIT: usize = 210;

pub fn phrases(text: &str) -> Vec<Phrase> {
    with_pronunciations(text, &HashMap::new())
}

/// Match before expanding numbers or abbreviations. A correction is a single mapped
/// token even if either spelling contains several words.
pub fn with_pronunciations(text: &str, corrections: &HashMap<String, String>) -> Vec<Phrase> {
    let readings = readings::Readings::new(corrections);
    let mut result = Vec::new();
    let mut start = 0;
    for line in text.split_inclusive(['\n', '\r', '\u{2028}', '\u{2029}', '\u{fffc}']) {
        let words = readings.separate_interruptions(tokenize(line, start));
        let mut sentence = Vec::new();
        let mut i = 0;
        while i < words.len() {
            let first = &words[i];
            let (count, reading) = readings.lookup(&words[i..]);
            i += count;
            let last = &words[i - 1];
            let prev = i.checked_sub(2).map_or("", |j| core(&words[j].text));
            let next = words.get(i).map_or("", |w| core(&w.text));
            let (spoken, end) = pronounce(&last.text, prev, next);
            let spoken = match reading {
                Some(mut correction) => {
                    if !end && last.text.ends_with('.') && correction.ends_with('.') {
                        correction.pop();
                    }
                    correction
                }
                None => spoken,
            };
            if cost(&spoken) <= LIMIT {
                sentence.push(Word { text: spoken, source: first.source.start..last.source.end });
            } else {
                // An unbroken token (OCR, a serial number) must never stall playback.
                emit(&mut result, &sentence);
                sentence.clear();
                split_word(&mut result, first);
            }
            if end {
                emit(&mut result, &sentence);
                sentence.clear();
            }
        }
        emit(&mut result, &sentence);
        start += line.encode_utf16().count();
    }
    result
}

/// A numeric reference may contain spaces. Keep editorial insertions and bracketed years.
fn citation(text: &str) -> Option<usize> {
    let end = text.char_indices().take(64).find(|(_, c)| *c == ']')?.0;
    let inner = &text[1..end];
    let mut numeric = false;
    for part in inner.split([',', ';', '–', '-', ' ']).filter(|s| !s.is_empty()) {
        if part.len() > 3 || !part.bytes().all(|c| c.is_ascii_digit()) { return None; }
        numeric = true;
    }
    numeric.then_some(end + 1)
}

fn tokenize(line: &str, base: usize) -> Vec<Word> {
    let mut words: Vec<Word> = Vec::new();
    let mut word = String::new();
    let mut cursor = base;
    let mut source = base..base;
    let mut rest = line;
    while let Some(c) = rest.chars().next() {
        if c == '[' && let Some(bytes) = citation(rest) {
            cursor += rest[..bytes].encode_utf16().count();
            rest = &rest[bytes..];
            continue;
        }
        rest = &rest[c.len_utf8()..];
        if c.is_whitespace() || c == '\u{fffc}' {
            if c == '\t' && words.is_empty() && word.strip_suffix('.').is_some_and(|s| s.parse::<usize>().is_ok()) {
                word.pop();
                word.push(',');
            }
            if !word.is_empty() { push_word(&mut words, std::mem::take(&mut word), source.clone()); }
        } else if !c.is_control() && !matches!(c, '\u{ad}' | '\u{200b}' | '\u{2060}' | '\u{2063}' | '\u{feff}' | '\u{200e}' | '\u{200f}') {
            if word.is_empty() { source.start = cursor; }
            word.push(c);
            source.end = cursor + c.len_utf16();
        }
        cursor += c.len_utf16();
    }
    if !word.is_empty() { push_word(&mut words, word, source); }
    words
}

fn push_word(words: &mut Vec<Word>, text: String, source: Range<usize>) {
    let body = core(&text);
    let url = ["https://", "http://", "www.", "mailto:"].iter().any(|s| body.get(..s.len()).is_some_and(|p| p.eq_ignore_ascii_case(s)));
    if url {
        // Omit the address, but retain the stop that belongs to the sentence.
        if let Some(last) = words.last_mut()
            && let Some(c @ ('.' | '?' | '!' | ',' | ';')) = text.chars().last()
            && !last.text.ends_with(['.', '?', '!']) {
            last.text.push(c);
        }
    } else if let Some(previous) = words.last_mut()
        && numbers::scaled_price(core(&previous.text), body) {
        previous.text.push(' ');
        previous.text.push_str(&text);
        previous.source.end = source.end;
    } else if text != "•" {
        words.push(Word { text, source });
    }
}

fn unquoted(text: &str) -> &str {
    text.trim_start_matches(['“', '‘', '"', '\'', '(', '[', '«'])
}

fn core(text: &str) -> &str {
    unquoted(text).trim_end_matches(['.', ',', ';', ':', '!', '?', '…', '”', '’', '"', '\'', ')', ']', '»'])
}

fn abbreviation(body: &str, prev: &str, next: &str) -> Option<&'static str> {
    Some(match body {
        "Dr" => "Doctor",
        "Mr" => "Mister",
        "Mrs" => "Missus",
        "Ms" => "Miz",
        "Prof" => "Professor",
        "Rev" => "Reverend",
        "Capt" => "Captain",
        "Lt" => "Lieutenant",
        "Gen" => "General",
        "Col" => "Colonel",
        "Jr" => "Junior",
        "Sr" => "Senior",
        "St" if next.starts_with(char::is_uppercase) => "Saint",
        "e.g" | "E.g" => "for example",
        "i.e" | "I.e" => "that is",
        "etc" => "et cetera",
        "vs" => "versus",
        "No" if next.starts_with(|c: char| c.is_ascii_digit()) => "number",
        "Fig" if next.starts_with(|c: char| c.is_ascii_digit()) => "figure",
        "pp" if next.starts_with(|c: char| c.is_ascii_digit()) => "pages",
        _ if next.starts_with(|c: char| c.is_ascii_digit()) && numbers::month(body).is_some() => numbers::month(body)?,
        _ if prev.ends_with(|c: char| c.is_ascii_digit()) => numbers::meridiem(body)?,
        _ => return None,
    })
}

fn pronounce(text: &str, prev: &str, next: &str) -> (String, bool) {
    let body = core(text);
    let prefix = text.len() - unquoted(text).len();
    let mut after = &text[prefix + body.len()..];
    let dot = after.starts_with('.') && !after.starts_with("..");
    let mut end = after.contains(['.', '?', '!', '…']) || text.ends_with(['。', '？', '！']);
    let mut spoken = None;
    if dot && let Some(expansion) = abbreviation(body, prev, next) {
        spoken = Some(expansion.to_owned());
        end = next.is_empty() || matches!(body, "Jr" | "Sr" | "etc" | "a.m" | "p.m" | "A.M" | "P.M") && next.starts_with(char::is_uppercase);
    } else if body.contains('.') && body.split('.').all(|s| s.len() == 1 && s.starts_with(|c: char| c.is_ascii_uppercase())) {
        // Keep dotted letters as a unit. The voice hears "A I" as an article and a pronoun.
        end = dot && (next.is_empty() || matches!(next, "I" | "He" | "She" | "They" | "It" | "We" | "The" | "Then" | "But" | "This"));
    } else if dot && body.len() == 1 && body.starts_with(char::is_uppercase) && next.starts_with(char::is_uppercase) {
        // Initials stay attached to the name and retain their periods for the phonemizer.
        end = false;
    } else if let Some(period) = numbers::meridiem(body).filter(|_| prev.ends_with(|c: char| c.is_ascii_digit())) {
        spoken = Some(period.into());
    } else if body == "&" {
        spoken = Some("and".to_owned());
    } else {
        spoken = numbers::number(body, prev, next);
    }
    // A reporting clause belongs to the same breath as the dialogue it follows.
    if next.starts_with(char::is_lowercase) && (after.contains(['”', '’', '"', '\'', '…']) || after.starts_with("...")) {
        end = false;
    }
    if let Some(spoken) = spoken {
        if dot && !end && !spoken.contains('.') { after = &after[1..]; }
        (format!("{}{spoken}{after}", &text[..prefix]), end)
    } else {
        (text.to_owned(), end)
    }
}

/// Reserve extra room for digits and initialisms the voice may expand into many phonemes.
fn cost(text: &str) -> usize {
    text.chars().map(|c| if c.is_ascii_digit() { 5 } else if c.is_ascii_uppercase() { 2 } else { c.len_utf16() }).sum()
}

fn emit(result: &mut Vec<Phrase>, mut words: &[Word]) {
    while !words.is_empty() {
        let mut used = 0;
        let mut count = 0;
        let mut clause = None;
        for word in words {
            used += usize::from(count > 0) + cost(&word.text);
            if used > LIMIT { break; }
            count += 1;
            if used >= LIMIT / 3 && word.text.trim_end_matches(['”', '"', ')']).ends_with([',', ';', ':', '—', '–']) {
                clause = Some(count);
            }
        }
        if count < words.len() { count = clause.unwrap_or(count); }
        let mut spoken = String::new();
        let mut spans = Vec::new();
        let mut at = 0;
        for (index, word) in words[..count].iter().enumerate() {
            if index > 0 && words[index - 1].source.end < word.source.start {
                spoken.push(' ');
                at += 1;
            }
            let start = at;
            spoken.push_str(&word.text);
            at += word.text.encode_utf16().count();
            spans.push(Span { source: word.source.clone(), spoken: start..at });
        }
        if spoken.contains(char::is_alphanumeric) { result.push(Phrase { spoken, spans }); }
        words = &words[count..];
    }
}

fn split_word(result: &mut Vec<Phrase>, word: &Word) {
    let mut at = word.source.start;
    let mut part = String::new();
    let mut used = 0;
    for cluster in word.text.graphemes(true) {
        let size = cost(cluster);
        if used + size > LIMIT {
            let end = at + part.encode_utf16().count();
            if !part.is_empty() { emit(result, &[Word { text: std::mem::take(&mut part), source: at..end }]); }
            at = end;
            used = 0;
        }
        if size > LIMIT {
            at += cluster.encode_utf16().count();
        } else {
            used += size;
            part.push_str(cluster);
        }
    }
    if !part.is_empty() { emit(result, &[Word { text: part, source: at..word.source.end }]); }
}
