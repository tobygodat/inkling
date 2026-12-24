//! Contextual performance direction and conservative named character attribution
//! for bounded narration excerpts.
//!
//! All source spans are UTF-16 offsets relative to `text`, and all spoken spans are
//! UTF-16 offsets relative to each `Phrase::spoken`. Analysis runs over the original
//! `text` (and `before`/`after` context) so exact character spellings survive upstream
//! normalization or pronunciation rewrites, while caller-normalized spoken text and
//! original spans are preserved and rebased across dialogue/tag splits.

use super::{Phrase, Span};

mod attribution;
mod delivery;
mod excerpt;
mod names;
mod phrasing;
mod quotes;
mod tags;
#[cfg(test)]
mod tests;
mod verbs;

use attribution::analyze_text;
use delivery::{compute_delivery, compute_pause};
use excerpt::Utf16Map;
use phrasing::build_pieces;

#[derive(Debug)]
pub struct Directed {
    pub phrase: Phrase,
    pub speaker: Option<String>,
    pub pace: f32,
    pub gain_db: f32,
    pub pause_ms: u32,
}

pub fn direct(
    text: &str,
    before: &str,
    after: &str,
    phrases: Vec<Phrase>,
    cast: bool,
) -> Vec<Directed> {
    if phrases.is_empty() {
        return Vec::new();
    }

    let text_map = Utf16Map::new(text);
    let analysis = analyze_text(text, before, after, &text_map);
    let pieces = build_pieces(phrases, &text_map, &analysis, cast);
    let mut directions = Vec::with_capacity(pieces.len());
    for (i, piece) in pieces.iter().enumerate() {
        let prev = i.checked_sub(1).map(|j| &pieces[j]);
        let next = pieces.get(i + 1);
        let (pace, gain) = compute_delivery(piece, prev, next, &analysis, cast);
        directions.push((
            pace,
            gain,
            compute_pause(piece, next, &analysis, text, after),
        ));
    }
    pieces
        .into_iter()
        .zip(directions)
        .map(|(piece, (pace, gain_db, pause_ms))| Directed {
            phrase: Phrase {
                spoken: piece.spoken,
                spans: piece.spans,
            },
            speaker: piece.speaker.filter(|_| cast),
            pace,
            gain_db,
            pause_ms,
        })
        .collect()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum DeliveryTone {
    Neutral,
    Whispered,
    Shouted,
    Hesitant,
    Urgent,
    Solemn,
    Brisk,
}

impl DeliveryTone {
    fn combine(self, other: Self) -> Self {
        match (self, other) {
            (Self::Neutral, x) | (x, Self::Neutral) => x,
            (Self::Whispered, _) | (_, Self::Whispered) => Self::Whispered,
            (Self::Shouted, _) | (_, Self::Shouted) => Self::Shouted,
            (Self::Hesitant, _) | (_, Self::Hesitant) => Self::Hesitant,
            (Self::Urgent, _) | (_, Self::Urgent) => Self::Urgent,
            (Self::Solemn, _) | (_, Self::Solemn) => Self::Solemn,
            (Self::Brisk, Self::Brisk) => Self::Brisk,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum PronounFamily {
    He,
    She,
    They,
}

fn pronoun_from_subject(word: &str) -> Option<PronounFamily> {
    match word.to_ascii_lowercase().as_str() {
        "he" => Some(PronounFamily::He),
        "she" => Some(PronounFamily::She),
        "they" => Some(PronounFamily::They),
        _ => None,
    }
}
