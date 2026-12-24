//! Divide spoken phrases at cast changes and rebase their source spans.

use super::attribution::{QuoteRegion, TextAnalysis};
use super::excerpt::{Utf16Map, slice_str_u16};
use super::{DeliveryTone, Phrase, Span};
use std::ops::Range;

pub(super) struct Piece {
    pub(super) spoken: String,
    pub(super) spans: Vec<Span>,
    pub(super) source_range: Range<usize>,
    pub(super) speaker: Option<String>,
    pub(super) is_quote: bool,
    pub(super) is_tag: bool,
    pub(super) is_pre_tag: bool,
    pub(super) tag_continues_quote: bool,
    pub(super) tone: DeliveryTone,
}

fn expand_straddling_spans(
    phrase: &Phrase,
    boundaries: &[usize],
    text_map: &Utf16Map<'_>,
) -> Vec<Span> {
    let mut current: Vec<Span> = phrase.spans.clone();
    if boundaries.is_empty() {
        return current;
    }

    for &cut in boundaries {
        let mut next = Vec::with_capacity(current.len() + 1);
        for span in current {
            if span.source.start < cut
                && cut < span.source.end
                && let Some((left, right)) = split_single_span(&span, cut, &phrase.spoken, text_map)
            {
                next.push(left);
                next.push(right);
                continue;
            }
            next.push(span);
        }
        current = next;
    }

    current
}

fn split_single_span(
    span: &Span,
    cut_source: usize,
    phrase_spoken: &str,
    text_map: &Utf16Map<'_>,
) -> Option<(Span, Span)> {
    let src_left = text_map.slice_u16(span.source.start..cut_source)?;
    let src_right = text_map.slice_u16(cut_source..span.source.end)?;
    let spoken_slice = slice_str_u16(phrase_spoken, span.spoken.clone())?;
    if src_left.is_empty() || src_right.is_empty() {
        return None;
    }

    // Case 1: Left side of original token matches prefix of spoken token verbatim.
    if spoken_slice.starts_with(src_left) {
        let delta = src_left.encode_utf16().count();
        let spoken_cut = span.spoken.start + delta;
        if spoken_cut > span.spoken.start && spoken_cut < span.spoken.end {
            return Some((
                Span {
                    source: span.source.start..cut_source,
                    spoken: span.spoken.start..spoken_cut,
                },
                Span {
                    source: cut_source..span.source.end,
                    spoken: spoken_cut..span.spoken.end,
                },
            ));
        }
    }

    // Case 2: Right side of original token matches suffix of spoken token verbatim.
    if spoken_slice.ends_with(src_right) {
        let right_u16 = src_right.encode_utf16().count();
        if right_u16 < span.spoken.end - span.spoken.start {
            let spoken_cut = span.spoken.end - right_u16;
            if spoken_cut > span.spoken.start && spoken_cut < span.spoken.end {
                return Some((
                    Span {
                        source: span.source.start..cut_source,
                        spoken: span.spoken.start..spoken_cut,
                    },
                    Span {
                        source: cut_source..span.source.end,
                        spoken: spoken_cut..span.spoken.end,
                    },
                ));
            }
        }
    }

    None
}

fn overlaps(a: &Range<usize>, b: &Range<usize>) -> bool {
    a.start < b.end && b.start < a.end
}

fn overlap_len(a: &Range<usize>, b: &Range<usize>) -> usize {
    a.end.min(b.end).saturating_sub(a.start.max(b.start))
}

fn quote_for_span<'a>(span: &Span, quotes: &'a [QuoteRegion]) -> Option<&'a QuoteRegion> {
    quotes
        .iter()
        .filter(|q| overlaps(&span.source, &q.source_u16))
        .max_by_key(|q| overlap_len(&span.source, &q.source_u16))
}

pub(super) fn build_pieces(
    phrases: Vec<Phrase>,
    text_map: &Utf16Map<'_>,
    analysis: &TextAnalysis,
    cast: bool,
) -> Vec<Piece> {
    let mut attributed_boundaries: Vec<usize> = Vec::new();
    if cast {
        for q in &analysis.quotes {
            if q.speaker.is_some() {
                attributed_boundaries.push(q.source_u16.start);
                attributed_boundaries.push(q.source_u16.end);
            }
        }
        attributed_boundaries.sort_unstable();
        attributed_boundaries.dedup();
    }

    let mut pieces = Vec::with_capacity(phrases.len());

    for phrase in phrases {
        if phrase.spans.is_empty() {
            pieces.push(Piece {
                spoken: phrase.spoken,
                spans: Vec::new(),
                source_range: 0..0,
                speaker: None,
                is_quote: false,
                is_tag: false,
                is_pre_tag: false,
                tag_continues_quote: false,
                tone: DeliveryTone::Neutral,
            });
            continue;
        }

        if !cast {
            let piece = make_unsplit_piece(phrase, None, analysis);
            pieces.push(piece);
            continue;
        }

        let expanded = expand_straddling_spans(&phrase, &attributed_boundaries, text_map);
        let owners: Vec<Option<String>> = expanded
            .iter()
            .map(|span| quote_for_span(span, &analysis.quotes).and_then(|q| q.speaker.clone()))
            .collect();

        // Group consecutive spans with identical speaker into runs.
        let mut runs: Vec<(usize, usize, Option<String>)> = Vec::new();
        for (idx, owner) in owners.into_iter().enumerate() {
            if let Some(last) = runs.last_mut()
                && last.2 == owner
            {
                last.1 = idx + 1;
            } else {
                runs.push((idx, idx + 1, owner));
            }
        }

        // Never create punctuation-only fragments by splitting: merge them into a neighbor.
        if runs.len() > 1 {
            let mut merged: Vec<(usize, usize, Option<String>)> = Vec::with_capacity(runs.len());
            for run in runs {
                let run_spoken = slice_str_u16(
                    &phrase.spoken,
                    expanded[run.0].spoken.start..expanded[run.1 - 1].spoken.end,
                )
                .unwrap_or("");
                if !run_spoken.chars().any(char::is_alphanumeric)
                    && let Some(prev) = merged.last_mut()
                {
                    prev.1 = run.1;
                    continue;
                }
                merged.push(run);
            }
            // Also check if the very first run ended up punctuation-only.
            if merged.len() > 1 {
                let first_spoken = slice_str_u16(
                    &phrase.spoken,
                    expanded[merged[0].0].spoken.start..expanded[merged[0].1 - 1].spoken.end,
                )
                .unwrap_or("");
                if !first_spoken.chars().any(char::is_alphanumeric) {
                    let first_start = merged[0].0;
                    merged.remove(0);
                    merged[0].0 = first_start;
                }
            }
            runs = merged;
        }

        let monotonic = expanded
            .windows(2)
            .all(|w| w[0].spoken.start <= w[0].spoken.end && w[0].spoken.end <= w[1].spoken.start)
            && expanded
                .last()
                .is_none_or(|s| s.spoken.start <= s.spoken.end);

        if runs.len() <= 1 || !monotonic {
            let speaker = (runs.len() == 1).then(|| runs[0].2.clone()).flatten();
            pieces.push(make_unsplit_piece(phrase, speaker, analysis));
            continue;
        }

        for (lo, hi, speaker) in runs {
            let base = expanded[lo].spoken.start;
            let end = expanded[hi - 1].spoken.end;
            let Some(sub_spoken) = slice_str_u16(&phrase.spoken, base..end) else {
                // Fallback if caller supplied out-of-range UTF-16 spans: keep unsplit safely.
                pieces.push(make_unsplit_piece(phrase, None, analysis));
                break;
            };
            let rebased_spans: Vec<Span> = expanded[lo..hi]
                .iter()
                .map(|s| Span {
                    source: s.source.clone(),
                    spoken: (s.spoken.start - base)..(s.spoken.end - base),
                })
                .collect();
            let sub_phrase = Phrase {
                spoken: sub_spoken.to_owned(),
                spans: rebased_spans,
            };
            pieces.push(make_unsplit_piece(sub_phrase, speaker, analysis));
        }
    }

    pieces
}

fn make_unsplit_piece(phrase: Phrase, speaker: Option<String>, analysis: &TextAnalysis) -> Piece {
    let source_range = match (phrase.spans.first(), phrase.spans.last()) {
        (Some(first), Some(last)) => first.source.start..last.source.end,
        _ => 0..0,
    };

    let mut is_quote = false;
    let mut tone = DeliveryTone::Neutral;
    for q in &analysis.quotes {
        if overlaps(&source_range, &q.source_u16) {
            is_quote = true;
            tone = tone.combine(q.tone);
        }
    }

    let mut is_tag = false;
    let mut is_pre_tag = false;
    let mut tag_continues_quote = false;
    if speaker.is_none() {
        for t in &analysis.tags {
            let ov = overlap_len(&source_range, &t.source_u16);
            let len = source_range.end.saturating_sub(source_range.start).max(1);
            if ov * 2 >= len {
                is_tag = true;
                is_pre_tag = t.is_pre;
                tag_continues_quote = t.continues_after;
                tone = tone.combine(t.tone);
                break;
            }
        }
    }

    Piece {
        spoken: phrase.spoken,
        spans: phrase.spans,
        source_range,
        speaker,
        is_quote,
        is_tag,
        is_pre_tag,
        tag_continues_quote,
        tone,
    }
}
