//! Timing and level changes for the narrator and cast.

use super::DeliveryTone;
use super::attribution::TextAnalysis;
use super::excerpt::{gap_has_paragraph_break, gap_has_scene_break, slice_str_u16};
use super::names::is_token_edge_punct;
use super::phrasing::Piece;

const PACE_MIN: f32 = 0.92;
const PACE_MAX: f32 = 1.06;
const GAIN_MIN: f32 = -2.0;
const GAIN_MAX: f32 = 2.0;

fn word_count(s: &str) -> usize {
    s.split_whitespace().count()
}

fn trimmed_end_punct(s: &str) -> &str {
    let without_closers = s
        .trim_end()
        .trim_end_matches(['”', '’', '"', '\'', '»', ')', ']']);
    let len = without_closers.len();
    let core_len = without_closers
        .trim_end_matches([
            '.', '!', '?', '…', ',', ';', ':', '—', '–', '。', '？', '！',
        ])
        .len();
    &without_closers[core_len..len]
}

fn ends_sentence(s: &str) -> bool {
    let p = trimmed_end_punct(s);
    p.contains(['.', '?', '!', '…', '。', '？', '！'])
}

fn has_emphatic_all_caps(s: &str) -> bool {
    let words: Vec<&str> = s.split_whitespace().collect();
    if words.len() < 2 {
        return false;
    }
    let mut caps_words = 0usize;
    let mut normal_words = 0usize;
    for raw in &words {
        let clean = raw.trim_matches(is_token_edge_punct);
        let alpha: Vec<char> = clean.chars().filter(|c| c.is_alphabetic()).collect();
        if alpha.is_empty() {
            continue;
        }
        if alpha.len() >= 3 && alpha.iter().all(|c| c.is_uppercase()) && !is_common_acronym(clean) {
            caps_words += 1;
        } else if alpha.iter().any(|c| c.is_lowercase()) {
            normal_words += 1;
        }
    }
    caps_words > 0 && normal_words > 0
}

fn is_common_acronym(word: &str) -> bool {
    matches!(
        word,
        "USA"
            | "FBI"
            | "CIA"
            | "NSA"
            | "NASA"
            | "CEO"
            | "CFO"
            | "CTO"
            | "DNA"
            | "RNA"
            | "GPS"
            | "URL"
            | "HTTP"
            | "HTTPS"
            | "PDF"
            | "EPUB"
            | "ISBN"
            | "UTC"
            | "GMT"
            | "EST"
            | "PST"
            | "CST"
            | "MST"
            | "NATO"
            | "UNESCO"
            | "UNICEF"
            | "WHO"
            | "BBC"
            | "CNN"
            | "NPR"
            | "III"
            | "VII"
            | "VIII"
            | "XII"
            | "XIII"
            | "XIV"
            | "XVI"
            | "XVII"
            | "XVIII"
    )
}

pub(super) fn prose_atmospheric_tone(s: &str) -> DeliveryTone {
    let mut quiet = usize::from(s.to_ascii_lowercase().contains("long breath"));
    let mut urgent = 0usize;
    for token in s.split(|c: char| !c.is_alphabetic()) {
        if token.is_empty() {
            continue;
        }
        match token.to_ascii_lowercase().as_str() {
            "silence" | "silent" | "silently" | "whisper" | "whispered" | "whispering" | "hush"
            | "hushed" | "stillness" | "quietly" | "softly" | "gently" | "grief" | "mourning"
            | "sorrow" | "tears" | "faintly" | "murmured" | "exhaled" | "sighed" | "murmuring"
            | "quiet" => quiet += 1,
            "suddenly" | "bolted" | "sprinted" | "crashed" | "shattered" | "exploded"
            | "screamed" | "panicked" | "frantic" | "alarm" | "thundered" | "leaped" | "lunged"
            | "slammed" | "urgently" | "struck" | "pounded" | "raced" | "screeched" | "dashed"
            | "shook" | "scrambled" => urgent += 1,
            _ => {}
        }
    }
    if quiet > urgent {
        DeliveryTone::Solemn
    } else if urgent > quiet {
        DeliveryTone::Urgent
    } else {
        DeliveryTone::Neutral
    }
}

pub(super) fn compute_delivery(
    piece: &Piece,
    prev: Option<&Piece>,
    next: Option<&Piece>,
    analysis: &TextAnalysis,
    cast: bool,
) -> (f32, f32) {
    let mut pace: f32 = 1.0;
    let mut gain: f32 = 0.0;
    let wc = word_count(&piece.spoken);
    let pure_tag = cast && piece.is_tag && !piece.is_quote && piece.speaker.is_none();

    if pure_tag {
        if matches!(
            piece.tone,
            DeliveryTone::Whispered | DeliveryTone::Hesitant | DeliveryTone::Solemn
        ) || prose_atmospheric_tone(&piece.spoken) == DeliveryTone::Solemn
        {
            pace -= 0.01;
            gain -= 0.95;
        } else if wc <= 7 {
            pace += 0.02;
            gain -= 0.45;
        } else {
            pace += 0.01;
            gain -= 0.2;
        }
        return (
            pace.clamp(PACE_MIN, PACE_MAX),
            gain.clamp(GAIN_MIN, GAIN_MAX),
        );
    }

    // Scale tone slightly softer when unsplit (`cast == false` combining quote + tag).
    let scale = if !cast && piece.is_tag && piece.is_quote {
        0.8
    } else {
        1.0
    };

    match piece.tone {
        DeliveryTone::Whispered => {
            pace -= 0.065 * scale;
            gain -= 2.0 * scale;
        }
        DeliveryTone::Shouted => {
            pace += 0.035 * scale;
            gain += 1.3 * scale;
        }
        DeliveryTone::Hesitant => {
            pace -= 0.05 * scale;
            gain -= 0.7 * scale;
        }
        DeliveryTone::Urgent => {
            pace += 0.04 * scale;
            gain += 0.6 * scale;
        }
        DeliveryTone::Solemn => {
            pace -= 0.035 * scale;
            gain -= 0.4 * scale;
        }
        DeliveryTone::Brisk => {
            pace += 0.025 * scale;
            gain += 0.3 * scale;
        }
        DeliveryTone::Neutral => {
            // Subtle atmospheric modulation for pure prose / untagged lines.
            match prose_atmospheric_tone(&piece.spoken) {
                DeliveryTone::Solemn => {
                    pace -= 0.015;
                    gain -= 0.25;
                }
                DeliveryTone::Urgent => {
                    pace += 0.02;
                    gain += 0.35;
                }
                // Let the mood decay over the first neutral sentence. It
                // never carries a character or a dramatic cue across a break.
                _ if prev.is_none() && analysis.preceding == DeliveryTone::Urgent => {
                    pace += 0.012;
                    gain += 0.2;
                }
                _ if prev.is_none() && analysis.preceding == DeliveryTone::Solemn => {
                    pace -= 0.012;
                    gain -= 0.2;
                }
                _ => {}
            }
        }
    }

    // Punctuation & typography cues
    let punct = trimmed_end_punct(&piece.spoken);
    if punct.contains('?') && punct.contains('!') {
        pace += 0.015;
        gain += 0.5;
    } else if punct.contains('!') {
        pace += 0.015;
        gain += 0.55;
        if wc <= 4 {
            pace += 0.01;
            gain += 0.25;
        }
    } else if punct.contains('?') {
        pace += 0.005;
        gain += 0.1;
    }

    if punct.contains('…') || punct.ends_with("...") || punct.ends_with('—') {
        pace -= 0.03;
        gain -= 0.4;
    }

    let trimmed = piece.spoken.trim();
    if trimmed.starts_with('(') && trimmed.ends_with(')') {
        pace += 0.02;
        gain -= 0.6;
    }

    if has_emphatic_all_caps(&piece.spoken) {
        gain += 0.4;
    }

    // Prose rhythm & sentence density
    let clause_marks = piece
        .spoken
        .chars()
        .filter(|c| matches!(c, ',' | ';' | '—'))
        .count();
    if wc >= 24 || (wc >= 16 && clause_marks >= 3) {
        pace -= 0.02;
    } else if wc <= 6
        && wc > 0
        && piece.tone == DeliveryTone::Neutral
        && (prev.is_some_and(|p| word_count(&p.spoken) <= 6)
            || next.is_some_and(|n| word_count(&n.spoken) <= 6))
    {
        pace += 0.015;
    }

    // Graceful deceleration before a scene break
    if next.is_none() && analysis.scene_break_after_text {
        pace -= 0.02;
        gain -= 0.25;
    }

    (
        pace.clamp(PACE_MIN, PACE_MAX),
        gain.clamp(GAIN_MIN, GAIN_MAX),
    )
}

fn paragraph_pause(piece: &Piece, reply: bool, following: DeliveryTone) -> u32 {
    let punct = trimmed_end_punct(&piece.spoken);
    if punct.contains('…') || punct.ends_with("...") {
        590
    } else if (piece.is_quote || piece.is_tag) && reply {
        // Leave less air between the two sides of a conversation.
        if punct.contains('?') || piece.is_tag {
            320
        } else {
            370
        }
    } else if following == DeliveryTone::Urgent {
        325
    } else if prose_atmospheric_tone(&piece.spoken) == DeliveryTone::Urgent {
        if reply { 350 } else { 410 }
    } else if following == DeliveryTone::Solemn
        || prose_atmospheric_tone(&piece.spoken) == DeliveryTone::Solemn
    {
        555
    } else if punct.contains('?') {
        520
    } else {
        475
    }
}

pub(super) fn compute_pause(
    piece: &Piece,
    next: Option<&Piece>,
    analysis: &TextAnalysis,
    text: &str,
    after: &str,
) -> u32 {
    let punct = trimmed_end_punct(&piece.spoken);
    let is_ellipsis = punct.contains('…') || punct.ends_with("...");

    if let Some(next_piece) = next {
        let gap = slice_str_u16(text, piece.source_range.end..next_piece.source_range.start)
            .unwrap_or("");

        // 1. Internal scene break between pieces inside `text`
        if gap_has_scene_break(gap) {
            return if is_ellipsis || punct.contains('?') {
                1000
            } else {
                950
            };
        }

        // 2. Internal paragraph break inside `text`
        if gap_has_paragraph_break(gap) {
            return paragraph_pause(
                piece,
                next_piece.is_quote,
                prose_atmospheric_tone(&next_piece.spoken),
            );
        }

        // 3. Dialogue tag boundaries (~130ms)
        if piece.is_quote && next_piece.is_tag && !next_piece.is_pre_tag {
            return if punct.contains([',', '—', '–']) {
                120
            } else {
                135
            };
        }
        if piece.is_tag && piece.is_pre_tag && next_piece.is_quote {
            return if punct.contains(':') { 145 } else { 130 };
        }
        if piece.is_tag && piece.tag_continues_quote && next_piece.is_quote {
            return if ends_sentence(&piece.spoken) {
                280
            } else {
                125
            };
        }

        // 4. Inter-clause splits within a sentence (~170ms)
        if !ends_sentence(&piece.spoken) {
            if punct.contains([';', ':']) {
                return 205;
            }
            if punct.contains([',', '—', '–']) {
                return 170;
            }
            return 105;
        }

        // 5. Normal sentence boundaries (~340ms)
        if is_ellipsis {
            return 410;
        }
        if punct.contains('?') {
            return 365;
        }
        if punct.contains('!') {
            return if word_count(&piece.spoken) <= 5 && word_count(&next_piece.spoken) <= 5 {
                310
            } else {
                355
            };
        }
        if piece.speaker != next_piece.speaker
            && (piece.speaker.is_some() || next_piece.speaker.is_some())
        {
            return 365;
        }
        if word_count(&piece.spoken) <= 5 && word_count(&next_piece.spoken) <= 5 {
            return 300;
        }
        return 340;
    }

    // Last piece of `text`
    if analysis.scene_break_after_text {
        return if is_ellipsis || punct.contains('?') {
            1000
        } else {
            950
        };
    }

    if analysis.mid_paragraph_after {
        if analysis.after_starts_with_tag {
            return 130;
        }
        if !ends_sentence(&piece.spoken) {
            if punct.contains([';', ':']) {
                return 205;
            }
            if punct.contains([',', '—', '–']) {
                return 170;
            }
            let after_cont = after
                .trim_start()
                .chars()
                .next()
                .is_some_and(char::is_lowercase);
            return if after_cont { 105 } else { 170 };
        }
        return 340;
    }

    paragraph_pause(
        piece,
        analysis.after_starts_with_dialogue,
        analysis.following,
    )
}
