//! Attribute only supported names, looking across at most one scene.

use super::delivery::prose_atmospheric_tone;
use super::excerpt::{
    Utf16Map, after_starts_with_scene_break, first_prose_paragraphs, gap_has_scene_break,
    is_line_break_char, last_prose_paragraph, split_paragraphs,
};
use super::names::{Tok, match_name_forward, title_pronoun_family, tokenize_slice};
use super::quotes::{QuoteKind, RawQuote, parse_quotes};
use super::tags::{TagMatch, parse_post_tag, parse_pre_tag};
use super::{DeliveryTone, PronounFamily};
use std::ops::Range;

#[derive(Clone, Debug, Default)]
struct PronounAnchor {
    sole_name: Option<String>,
    family: Option<PronounFamily>,
    ambiguous: bool,
}

impl PronounAnchor {
    fn resolve(&self, wanted: PronounFamily) -> Option<String> {
        if self.ambiguous {
            return None;
        }
        if self.family == Some(wanted) {
            self.sole_name.clone()
        } else {
            None
        }
    }

    fn observe_text(&mut self, text: &str) {
        // Inspect narrative text (outside quotes) for named characters and explicit pronoun anchors.
        let quotes = parse_quotes(text, None, None, false);
        let mut cursor = 0usize;
        let mut non_quoted_segments = Vec::new();
        for q in &quotes {
            if q.start > cursor {
                non_quoted_segments.push(&text[cursor..q.start]);
            }
            cursor = q.end;
        }
        if cursor < text.len() {
            non_quoted_segments.push(&text[cursor..]);
        }

        for seg in non_quoted_segments {
            let toks = tokenize_slice(seg, 0);
            let mut i = 0usize;
            while i < toks.len() {
                if let Some((end, name)) = match_name_forward(seg, &toks, i) {
                    if let Some(existing) = &self.sole_name {
                        if existing != name {
                            self.ambiguous = true;
                        }
                    } else {
                        self.sole_name = Some(name.to_owned());
                    }
                    // A title or a simple self-directed action can support
                    // a pronoun. A name in object position cannot.
                    if i == 0 || toks[i - 1].trail_punct.contains(['.', '!', '?']) {
                        if let Some(family) = title_pronoun_family(toks[i].core) {
                            self.record_family(family);
                        }
                        if toks[end - 1].trail_punct.is_empty()
                            && let Some(family) = self_reference(&toks[end..])
                        {
                            self.record_family(family);
                        }
                    }
                    i = end;
                    continue;
                }
                i += 1;
            }
        }
    }

    fn record_family(&mut self, fam: PronounFamily) {
        if let Some(existing) = self.family {
            if existing != fam {
                self.ambiguous = true;
            }
        } else {
            self.family = Some(fam);
        }
    }
}

/// "Ava shook her head" is useful evidence. "Ava looked at her watch"
/// could be referring to someone else. Never scan across clauses for a match.
fn self_reference(toks: &[Tok<'_>]) -> Option<PronounFamily> {
    let [verb, pronoun, rest @ ..] = toks else {
        return None;
    };
    if !verb.trail_punct.is_empty() || !verb.core.starts_with(char::is_lowercase) {
        return None;
    }
    let pronoun_text = pronoun.core.to_ascii_lowercase();
    match pronoun_text.as_str() {
        "himself" => return Some(PronounFamily::He),
        "herself" => return Some(PronounFamily::She),
        "themself" | "themselves" => return Some(PronounFamily::They),
        _ => {}
    }
    if !pronoun.trail_punct.is_empty()
        || !matches!(
            verb.core,
            "shook"
                | "shakes"
                | "nodded"
                | "nods"
                | "tilted"
                | "turned"
                | "bowed"
                | "raised"
                | "lowered"
                | "rubbed"
                | "closed"
                | "opened"
                | "folded"
                | "shrugged"
                | "cleared"
                | "held"
                | "bit"
                | "clenched"
                | "rolled"
        )
        || !matches!(
            rest.first()?.core,
            "head"
                | "eyes"
                | "hands"
                | "hand"
                | "arms"
                | "fists"
                | "shoulders"
                | "throat"
                | "face"
                | "lip"
                | "lips"
                | "breath"
                | "eyebrows"
                | "voice"
        )
    {
        return None;
    }
    match pronoun_text.as_str() {
        "his" => Some(PronounFamily::He),
        "her" => Some(PronounFamily::She),
        "their" => Some(PronounFamily::They),
        _ => None,
    }
}

#[derive(Clone, Debug)]
pub(super) struct QuoteRegion {
    pub(super) source_u16: Range<usize>,
    pub(super) speaker: Option<String>,
    pub(super) tone: DeliveryTone,
}

#[derive(Clone, Debug)]
pub(super) struct TagRegion {
    pub(super) source_u16: Range<usize>,
    pub(super) is_pre: bool,
    pub(super) continues_after: bool,
    pub(super) tone: DeliveryTone,
}

#[derive(Debug)]
pub(super) struct TextAnalysis {
    pub(super) quotes: Vec<QuoteRegion>,
    pub(super) tags: Vec<TagRegion>,
    pub(super) preceding: DeliveryTone,
    pub(super) following: DeliveryTone,
    pub(super) scene_break_after_text: bool,
    pub(super) mid_paragraph_after: bool,
    pub(super) after_starts_with_tag: bool,
    pub(super) after_starts_with_dialogue: bool,
}

#[derive(Clone, Debug)]
struct AnalyzedQuote {
    raw: RawQuote,
    speaker: Option<String>,
    tone: DeliveryTone,
    post_tag: Option<TagMatch>,
    pre_tag: Option<TagMatch>,
}

fn analyze_paragraph(
    para: &str,
    open_from_before: Option<(QuoteKind, Option<String>, DeliveryTone)>,
    pre_context_speaker: Option<(String, DeliveryTone)>,
    mut anchor: PronounAnchor,
    next_para_first_char: Option<char>,
    mid_paragraph_continuation: bool,
) -> (Vec<AnalyzedQuote>, PronounAnchor) {
    let raw_quotes = parse_quotes(
        para,
        open_from_before.as_ref().map(|(k, _, _)| *k),
        next_para_first_char,
        mid_paragraph_continuation,
    );
    let mut analyzed: Vec<AnalyzedQuote> = Vec::with_capacity(raw_quotes.len());

    // First pass: check local pre-tags and post-tags for each quote.
    for (idx, q) in raw_quotes.iter().enumerate() {
        let pre_start = idx.checked_sub(1).map_or(0, |j| raw_quotes[j].end);
        let pre_end = q.start;
        let post_start = q.end;
        let post_end = raw_quotes.get(idx + 1).map_or(para.len(), |n| n.start);

        // Update local pronoun anchor from narrative prose before this quote.
        if pre_end > pre_start {
            let local_seg = &para[pre_start..pre_end];
            // If this paragraph introduces its own named character, use a fresh paragraph anchor
            // so a character from `before` does not collide with a new sole character here.
            let mut fresh = PronounAnchor::default();
            fresh.observe_text(local_seg);
            if fresh.sole_name.is_some() {
                anchor = fresh;
            }
        }

        if q.ambiguous {
            analyzed.push(AnalyzedQuote {
                raw: q.clone(),
                speaker: None,
                tone: DeliveryTone::Neutral,
                post_tag: None,
                pre_tag: None,
            });
            continue;
        }

        let pre_tag = if pre_end > pre_start {
            parse_pre_tag(para, pre_start, pre_end, false)
        } else {
            None
        };
        let post_tag = if post_end > post_start {
            parse_post_tag(
                para,
                post_start,
                post_end,
                q.end_punct,
                idx + 1 < raw_quotes.len(),
            )
        } else {
            None
        };

        let mut tone = DeliveryTone::Neutral;
        if let Some(t) = &pre_tag {
            tone = tone.combine(t.tone);
        }
        if let Some(t) = &post_tag {
            tone = tone.combine(t.tone);
        }

        let pre_ambig = pre_tag.as_ref().is_some_and(|t| t.ambiguous);
        let post_ambig = post_tag.as_ref().is_some_and(|t| t.ambiguous);

        let speaker = if pre_ambig || post_ambig {
            None
        } else {
            let pre_sp = pre_tag.as_ref().and_then(|t| t.speaker.clone());
            let post_sp = post_tag.as_ref().and_then(|t| t.speaker.clone());
            match (pre_sp, post_sp) {
                (Some(a), Some(b)) if a == b => Some(a),
                (Some(_), Some(_)) => None, // Conflicting tags -> conservative None
                (Some(a), None) | (None, Some(a)) => Some(a),
                (None, None) => {
                    // Try conservative explicit pronoun anchor if a tag had a pronoun.
                    let pron = post_tag
                        .as_ref()
                        .and_then(|t| t.pronoun)
                        .or_else(|| pre_tag.as_ref().and_then(|t| t.pronoun));
                    pron.and_then(|p| anchor.resolve(p))
                }
            }
        };

        analyzed.push(AnalyzedQuote {
            raw: q.clone(),
            speaker,
            tone,
            post_tag,
            pre_tag,
        });
    }

    // Apply incoming cross-paragraph continuation on quote 0 if no explicit local attribution.
    if let Some(first) = analyzed.first_mut()
        && !first.raw.ambiguous
        && first.speaker.is_none()
        && first.raw.start <= para.len() - para.trim_start().len()
    {
        if let Some((_, Some(sp), t)) = &open_from_before {
            first.speaker = Some(sp.clone());
            first.tone = first.tone.combine(*t);
        } else if let Some((sp, t)) = &pre_context_speaker {
            first.speaker = Some(sp.clone());
            first.tone = first.tone.combine(*t);
        }
    }

    // Second pass: propagate speaker across interrupted / same-turn dialogue within the paragraph.
    for idx in 0..analyzed.len().saturating_sub(1) {
        let can_propagate = analyzed[idx].speaker.is_some()
            && !analyzed[idx].raw.ambiguous
            && analyzed[idx]
                .post_tag
                .as_ref()
                .is_some_and(|t| t.continues_quote && !t.ambiguous);
        if can_propagate {
            let next = &analyzed[idx + 1];
            let next_has_conflict = next.raw.ambiguous
                || next.speaker.is_some()
                || next
                    .pre_tag
                    .as_ref()
                    .is_some_and(|t| t.ambiguous || t.speaker.is_some())
                || next
                    .post_tag
                    .as_ref()
                    .is_some_and(|t| t.ambiguous || t.speaker.is_some());
            if !next_has_conflict {
                let sp = analyzed[idx].speaker.clone();
                let tone = analyzed[idx].tone;
                analyzed[idx + 1].speaker = sp;
                analyzed[idx + 1].tone = analyzed[idx + 1].tone.combine(tone);
            }
        }
    }

    // Update trailing anchor with narrative after the last quote.
    let tail_start = raw_quotes.last().map_or(0, |q| q.end);
    if tail_start < para.len() {
        let tail = &para[tail_start..];
        let mut fresh = PronounAnchor::default();
        fresh.observe_text(tail);
        if fresh.sole_name.is_some() {
            anchor = fresh;
        }
    }

    (analyzed, anchor)
}

struct BeforeContext {
    open_quote: Option<(QuoteKind, Option<String>, DeliveryTone)>,
    pre_speaker: Option<(String, DeliveryTone)>,
    anchor: PronounAnchor,
}

fn analyze_before_context(
    before: &str,
    mid_paragraph_before: bool,
    first_para_first_char: Option<char>,
) -> BeforeContext {
    let Some(last_para) = last_prose_paragraph(before) else {
        return BeforeContext {
            open_quote: None,
            pre_speaker: None,
            anchor: PronounAnchor::default(),
        };
    };

    let mut anchor = PronounAnchor::default();
    anchor.observe_text(last_para);

    let (analyzed, anchor) = analyze_paragraph(
        last_para,
        None,
        None,
        anchor,
        first_para_first_char,
        mid_paragraph_before,
    );

    // Case 1: `before` ends with an unclosed quote continuing into `text`
    if let Some(last_q) = analyzed.last()
        && last_q.raw.unclosed
    {
        if mid_paragraph_before {
            return BeforeContext {
                open_quote: Some((last_q.raw.kind, last_q.speaker.clone(), last_q.tone)),
                pre_speaker: None,
                anchor,
            };
        }
        if first_para_first_char.is_some_and(|c| last_q.raw.kind.opens_with(&c.to_string())) {
            // Multi-paragraph quote: `text` opens with its own `“`, so pass speaker without forcing
            // an unclosed-from-byte-0 quote span.
            return BeforeContext {
                open_quote: None,
                pre_speaker: last_q.speaker.clone().map(|s| (s, last_q.tone)),
                anchor,
            };
        }
    }

    // Case 2: `before` ends with an explicit pre-quote colon (`Dr. Vance said:`) or
    // mid-paragraph pre-tag (`Elena said, `).
    let tail_start = analyzed.last().map_or(0, |q| q.raw.end);
    if tail_start < last_para.len() {
        let allow_colon_only = !mid_paragraph_before;
        if let Some(pre) = parse_pre_tag(last_para, tail_start, last_para.len(), allow_colon_only)
            && !pre.ambiguous
            && let Some(sp) = pre.speaker
        {
            return BeforeContext {
                open_quote: None,
                pre_speaker: Some((sp, pre.tone)),
                anchor,
            };
        }
    }

    BeforeContext {
        open_quote: None,
        pre_speaker: None,
        anchor,
    }
}

fn lookahead_after_unclosed_quote(after: &str, kind: QuoteKind) -> Option<(String, DeliveryTone)> {
    let paras = first_prose_paragraphs(after);
    for (idx, p) in paras.iter().enumerate() {
        if !kind.opens_with(p) {
            break;
        }
        let next_first = paras
            .get(idx + 1)
            .and_then(|n| n.trim_start().chars().next());
        let (analyzed, _) =
            analyze_paragraph(p, None, None, PronounAnchor::default(), next_first, false);
        if let Some(first) = analyzed.first() {
            if let Some(sp) = &first.speaker {
                return Some((sp.clone(), first.tone));
            }
            if !first.raw.unclosed {
                break;
            }
        } else {
            break;
        }
    }
    None
}

pub(super) fn analyze_text(
    text: &str,
    before: &str,
    after: &str,
    text_map: &Utf16Map<'_>,
) -> TextAnalysis {
    let paras = split_paragraphs(text);
    let scene_break_after_text = after_starts_with_scene_break(after)
        || paras.last().is_some_and(|p| p.scene_break_after)
        || (paras.is_empty() && gap_has_scene_break(text));

    let mid_paragraph_before = !before.is_empty()
        && !before.ends_with(is_line_break_char)
        && !text.starts_with(is_line_break_char);
    let mid_paragraph_after = !after.is_empty()
        && !text.ends_with(is_line_break_char)
        && !after.starts_with(is_line_break_char)
        && !scene_break_after_text;

    let first_para_first_char = paras
        .first()
        .and_then(|p| text[p.start..p.end].trim_start().chars().next());

    let BeforeContext {
        open_quote: mut open_from_before,
        pre_speaker: mut pre_ctx_speaker,
        mut anchor,
    } = if paras.first().is_some_and(|p| p.scene_break_before) {
        BeforeContext {
            open_quote: None,
            pre_speaker: None,
            anchor: PronounAnchor::default(),
        }
    } else {
        analyze_before_context(before, mid_paragraph_before, first_para_first_char)
    };

    let after_first_para = first_prose_paragraphs(after).into_iter().next();
    let after_first_char = after_first_para.and_then(|p| p.trim_start().chars().next());
    let after_starts_with_dialogue =
        after_first_char.is_some_and(|c| matches!(c, '“' | '"' | '«' | '‘'));

    let mut quotes = Vec::new();
    let mut tags = Vec::new();
    let mut after_starts_with_tag = false;

    for (p_idx, para_slice) in paras.iter().enumerate() {
        if para_slice.scene_break_before {
            open_from_before = None;
            pre_ctx_speaker = None;
            anchor = PronounAnchor::default();
        }

        let para_str = &text[para_slice.start..para_slice.end];
        let next_first = if let Some(next_p) = paras.get(p_idx + 1) {
            if next_p.scene_break_before {
                None
            } else {
                text[next_p.start..next_p.end].trim_start().chars().next()
            }
        } else if !scene_break_after_text {
            after_first_char
        } else {
            None
        };
        let mid_after_here = p_idx + 1 == paras.len() && mid_paragraph_after;

        let (mut analyzed, next_anchor) = analyze_paragraph(
            para_str,
            open_from_before.take(),
            pre_ctx_speaker.take(),
            anchor,
            next_first,
            mid_after_here,
        );

        // Look ahead into `after` for the last paragraph of `text` if needed.
        if p_idx + 1 == paras.len()
            && !scene_break_after_text
            && let Some(last_q) = analyzed.last_mut()
        {
            if last_q.raw.unclosed && last_q.speaker.is_none() && !mid_paragraph_after {
                if let Some((sp, tone)) = lookahead_after_unclosed_quote(after, last_q.raw.kind) {
                    last_q.speaker = Some(sp);
                    last_q.tone = last_q.tone.combine(tone);
                }
            } else if mid_paragraph_after && last_q.raw.end == para_str.len() {
                // Quote closed right at the end of `text`, and `after` continues the same paragraph.
                if let Some(after_line) = after_first_para
                    && let Some(post) =
                        parse_post_tag(after_line, 0, after_line.len(), last_q.raw.end_punct, false)
                {
                    after_starts_with_tag = true;
                    if last_q.speaker.is_none() && !post.ambiguous {
                        last_q.speaker = post.speaker;
                    }
                    last_q.tone = last_q.tone.combine(post.tone);
                }
            }
        }

        // Carry unclosed multi-paragraph quote state to next paragraph inside `text`.
        if let Some(last_q) = analyzed.last()
            && last_q.raw.unclosed
            && !para_slice.scene_break_after
        {
            pre_ctx_speaker = last_q.speaker.clone().map(|s| (s, last_q.tone));
        }

        for q in analyzed {
            let q_u16 = text_map.byte_range_to_u16(
                (para_slice.start + q.raw.start)..(para_slice.start + q.raw.end),
            );
            if let Some(pre) = q.pre_tag {
                let r_u16 = text_map.byte_range_to_u16(
                    (para_slice.start + pre.range.start)..(para_slice.start + pre.range.end),
                );
                tags.push(TagRegion {
                    source_u16: r_u16,
                    is_pre: true,
                    continues_after: false,
                    tone: pre.tone,
                });
            }
            if let Some(post) = q.post_tag {
                let r_u16 = text_map.byte_range_to_u16(
                    (para_slice.start + post.range.start)..(para_slice.start + post.range.end),
                );
                tags.push(TagRegion {
                    source_u16: r_u16,
                    is_pre: false,
                    continues_after: post.continues_quote,
                    tone: post.tone,
                });
            }
            quotes.push(QuoteRegion {
                source_u16: q_u16,
                speaker: q.speaker,
                tone: q.tone,
            });
        }

        anchor = next_anchor;
    }

    TextAnalysis {
        quotes,
        tags,
        preceding: last_prose_paragraph(before)
            .filter(|_| !paras.first().is_some_and(|p| p.scene_break_before))
            .map_or(DeliveryTone::Neutral, prose_atmospheric_tone),
        following: after_first_para.map_or(DeliveryTone::Neutral, prose_atmospheric_tone),
        scene_break_after_text,
        mid_paragraph_after,
        after_starts_with_tag,
        after_starts_with_dialogue,
    }
}
