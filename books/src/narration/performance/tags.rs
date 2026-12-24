//! Recognize the speaker before or after a quotation.

use super::names::{Tok, match_name_backward, match_name_forward, tokenize_slice};
use super::verbs::{
    VerbInfo, classify_speech_verb, is_adverb_modifier, is_dash_pause_verb, is_negation_word,
    is_object_pronoun, is_phrasal_speech_verb, is_preposition, tone_from_tag_text,
};
use super::{DeliveryTone, PronounFamily, pronoun_from_subject};
use std::ops::Range;

#[derive(Clone, Debug)]
pub(super) struct TagMatch {
    pub(super) speaker: Option<String>,
    pub(super) pronoun: Option<PronounFamily>,
    pub(super) tone: DeliveryTone,
    pub(super) range: Range<usize>,
    pub(super) continues_quote: bool,
    pub(super) ambiguous: bool,
}

fn has_negation_before(toks: &[Tok<'_>], verb_idx: usize) -> bool {
    let lo = verb_idx.saturating_sub(3);
    for t in &toks[lo..verb_idx] {
        if !t.trail_punct.is_empty() {
            continue;
        }
        if is_negation_word(t.core) {
            return true;
        }
    }
    false
}

/// Check whether `toks[name_start..=name_end]` is part of a compound subject (`A and B` or `A or B`).
fn is_compound_subject(para: &str, toks: &[Tok<'_>], name_start: usize, name_end: usize) -> bool {
    // Check right side: `<Name> and <Name>`
    if name_end + 2 < toks.len()
        && matches!(
            toks[name_end + 1].core.to_ascii_lowercase().as_str(),
            "and" | "or"
        )
        && (match_name_forward(para, toks, name_end + 2).is_some()
            || pronoun_from_subject(toks[name_end + 2].core).is_some())
    {
        return true;
    }
    // Check left side: `<Name> and <Name>`
    if name_start >= 2
        && matches!(
            toks[name_start - 1].core.to_ascii_lowercase().as_str(),
            "and" | "or"
        )
        && toks[name_start - 1].trail_punct.is_empty()
        && toks[name_start - 2].trail_punct.is_empty()
        && (match_name_backward(para, toks, name_start - 2).is_some()
            || pronoun_from_subject(toks[name_start - 2].core).is_some())
    {
        return true;
    }
    false
}

/// Find the byte offset of the first sentence end inside `s` (skipping abbreviation/initial dots).
fn first_sentence_end(s: &str, base: usize) -> usize {
    let toks = tokenize_slice(s, base);
    for tok in &toks {
        if tok.trail_punct.contains(['.', '!', '?', ';']) {
            return tok.end + tok.trail_punct.len();
        }
    }
    base + s.len()
}

/// Find the byte offset in `s` where the final sentence begins (skipping abbreviation/initial dots).
fn last_sentence_start(s: &str, base: usize) -> usize {
    let toks = tokenize_slice(s, base);
    for (idx, tok) in toks.iter().enumerate().rev() {
        if idx + 1 < toks.len() && tok.trail_punct.contains(['.', '!', '?']) {
            return toks[idx + 1].start;
        }
    }
    base
}

pub(super) fn parse_post_tag(
    para: &str,
    post_start: usize,
    post_end: usize,
    quote_end_punct: Option<char>,
    followed_by_quote: bool,
) -> Option<TagMatch> {
    let slice = &para[post_start..post_end];
    let trimmed = slice.trim_start();
    if trimmed.is_empty() {
        return None;
    }
    let dash_interrupted = followed_by_quote
        && (trimmed.starts_with('—') || trimmed.starts_with('–'))
        && (slice.trim_end().ends_with('—') || slice.trim_end().ends_with('–'));

    let sent_end = first_sentence_end(slice, post_start).min(post_end);
    let sent = &para[post_start..sent_end];
    let toks = tokenize_slice(sent, post_start);
    if toks.is_empty() {
        return None;
    }

    let after_period = quote_end_punct == Some('.') && !dash_interrupted;

    // If the quote ended with a period and the following clause ends with `,` or `:` right
    // before another quote (e.g. `“First.” Elena said, “Second.”`), that clause introduces
    // the NEXT quote rather than tagging the previous one.
    if after_period
        && followed_by_quote
        && sent.trim_end().ends_with([',', ':'])
        && para[sent_end..post_end].trim().is_empty()
    {
        return None;
    }

    // Skip up to 2 leading adverbs (e.g. `softly said Elena`)
    let mut lead = 0usize;
    while lead < toks.len()
        && lead < 2
        && is_adverb_modifier(toks[lead].core)
        && toks[lead].trail_punct.is_empty()
    {
        lead += 1;
    }

    // Pattern 1: Inverted `<verb> [particle] [adv]* <Name|Pronoun>`
    if lead < toks.len() {
        let mut verb_info = None;
        let mut after_verb = lead + 1;
        if lead + 1 < toks.len()
            && toks[lead].trail_punct.is_empty()
            && let Some(phrasal) = is_phrasal_speech_verb(toks[lead].core, toks[lead + 1].core)
        {
            verb_info = Some(phrasal);
            after_verb = lead + 2;
        } else if let Some(info) = classify_speech_verb(toks[lead].core) {
            verb_info = Some(info);
        }

        if let Some(info) = verb_info
            && info.invertible
            && (!after_period || info.strict)
            && !has_negation_before(&toks, lead)
        {
            let mut subj_idx = after_verb;
            while subj_idx < toks.len()
                && subj_idx < after_verb + 2
                && is_adverb_modifier(toks[subj_idx].core)
                && toks[subj_idx].trail_punct.is_empty()
            {
                subj_idx += 1;
            }
            if subj_idx < toks.len() {
                let tone = info.tone.combine(tone_from_tag_text(sent));
                let continues = followed_by_quote
                    && post_continues_quote(para, sent_end, post_end, sent, dash_interrupted);
                if let Some((name_end, name)) = match_name_forward(para, &toks, subj_idx) {
                    let ambiguous = is_compound_subject(para, &toks, subj_idx, name_end - 1);
                    return Some(TagMatch {
                        speaker: (!ambiguous).then(|| name.to_owned()),
                        pronoun: None,
                        tone,
                        range: post_start..sent_end,
                        continues_quote: continues,
                        ambiguous,
                    });
                }
                if let Some(pron) = pronoun_from_subject(toks[subj_idx].core) {
                    return Some(TagMatch {
                        speaker: None,
                        pronoun: Some(pron),
                        tone,
                        range: post_start..sent_end,
                        continues_quote: continues,
                        ambiguous: false,
                    });
                }
                // Known dialogue verb with unnamed subject (e.g. `said the captain`):
                // still record as a dialogue tag for pause/tone, with speaker=None.
                return Some(TagMatch {
                    speaker: None,
                    pronoun: None,
                    tone,
                    range: post_start..sent_end,
                    continues_quote: continues,
                    ambiguous: false,
                });
            }
        }
    }

    // Pattern 2: Standard `<Name|Pronoun|Subject> [adv]* <verb> [particle]`
    // Try named subject starting at `lead`, or pronoun at `lead`.
    let subject = if lead < toks.len() {
        if let Some((name_end, name)) = match_name_forward(para, &toks, lead) {
            let ambiguous = is_compound_subject(para, &toks, lead, name_end - 1);
            if ambiguous {
                // Skip past `and <Name2>` to check if a speech verb follows.
                let mut v = name_end;
                if v + 1 < toks.len()
                    && matches!(toks[v].core.to_ascii_lowercase().as_str(), "and" | "or")
                {
                    v += 1;
                    if let Some((end2, _)) = match_name_forward(para, &toks, v) {
                        v = end2;
                    } else {
                        v += 1;
                    }
                }
                Some((None, None, v, true))
            } else {
                Some((Some(name.to_owned()), None, name_end, false))
            }
        } else {
            pronoun_from_subject(toks[lead].core).map(|pron| (None, Some(pron), lead + 1, false))
        }
    } else {
        None
    };

    if let Some((speaker, pronoun, mut v_idx, ambiguous)) = subject {
        // Allow optional adverbs before verb (reject if negated!).
        let mut negated = false;
        let scan_limit = (v_idx + 3).min(toks.len());
        while v_idx < scan_limit {
            if is_negation_word(toks[v_idx].core) {
                negated = true;
                break;
            }
            if is_adverb_modifier(toks[v_idx].core) && toks[v_idx].trail_punct.is_empty() {
                v_idx += 1;
                continue;
            }
            break;
        }
        if !negated && v_idx < toks.len() {
            let mut verb_info = None;
            if v_idx + 1 < toks.len()
                && toks[v_idx].trail_punct.is_empty()
                && let Some(phrasal) =
                    is_phrasal_speech_verb(toks[v_idx].core, toks[v_idx + 1].core)
            {
                verb_info = Some(phrasal);
            } else if let Some(info) = classify_speech_verb(toks[v_idx].core) {
                verb_info = Some(info);
            } else if dash_interrupted && is_dash_pause_verb(toks[v_idx].core) {
                verb_info = Some(VerbInfo {
                    tone: DeliveryTone::Hesitant,
                    strict: true,
                    invertible: false,
                    takes_addressee: false,
                });
            }

            if let Some(info) = verb_info
                && (!after_period || info.strict)
            {
                let tone = info.tone.combine(tone_from_tag_text(sent));
                let continues = followed_by_quote
                    && post_continues_quote(para, sent_end, post_end, sent, dash_interrupted);
                return Some(TagMatch {
                    speaker: if ambiguous { None } else { speaker },
                    pronoun: if ambiguous { None } else { pronoun },
                    tone,
                    range: post_start..sent_end,
                    continues_quote: continues,
                    ambiguous,
                });
            }
        }
    }

    // Unnamed NP tag like `the captain whispered.` -> no speaker, still captures tag range & tone.
    if !after_period {
        for (idx, tok) in toks.iter().enumerate().take(5) {
            if is_negation_word(tok.core) {
                return None;
            }
            if let Some(info) = classify_speech_verb(tok.core)
                && idx > 0
            {
                let tone = info.tone.combine(tone_from_tag_text(sent));
                let continues = followed_by_quote
                    && post_continues_quote(para, sent_end, post_end, sent, dash_interrupted);
                return Some(TagMatch {
                    speaker: None,
                    pronoun: None,
                    tone,
                    range: post_start..sent_end,
                    continues_quote: continues,
                    ambiguous: false,
                });
            }
        }
    }

    None
}

fn post_continues_quote(
    para: &str,
    sent_end: usize,
    post_end: usize,
    sent: &str,
    dash_interrupted: bool,
) -> bool {
    if dash_interrupted {
        return true;
    }
    // Any remaining text after the tag sentence before the next quote?
    let rest = para[sent_end..post_end].trim();
    if !rest.is_empty() {
        return false;
    }
    let trimmed = sent.trim_end();
    trimmed.ends_with([',', ';', ':', '—', '–', '.'])
}

pub(super) fn parse_pre_tag(
    para: &str,
    pre_start: usize,
    pre_end: usize,
    allow_colon_only_end: bool,
) -> Option<TagMatch> {
    let slice = &para[pre_start..pre_end];
    let trimmed = slice.trim_end();
    if trimmed.is_empty() {
        return None;
    }
    let ends_comma_or_colon = trimmed.ends_with([',', ':', '—', '–']);
    let ends_sentence_stop = trimmed.ends_with(['.', '!', '?']);
    if ends_sentence_stop {
        return None;
    }
    if allow_colon_only_end && !trimmed.ends_with(':') {
        return None;
    }

    let sent_start = last_sentence_start(slice, pre_start);
    let sent = &para[sent_start..pre_end];
    let toks = tokenize_slice(sent, sent_start);
    if toks.is_empty() {
        return None;
    }

    // Scan backward from end of `toks` to locate the speech verb introducing the quote.
    // Allow trailing adverbs, short prepositional phrases (`to Marcus`, `in a whisper`),
    // or a direct addressee right after an addressee-taking verb (`told Marcus`, `asked him`).
    let mut verb_idx: Option<(usize, VerbInfo)> = None;
    let max_back = toks.len().saturating_sub(7);

    let mut i = toks.len();
    while i > max_back {
        i -= 1;
        // Check phrasal speech verb `toks[i] + toks[i+1]`
        if i + 1 < toks.len()
            && let Some(info) = is_phrasal_speech_verb(toks[i].core, toks[i + 1].core)
            && valid_pre_tag_tail(para, &toks, i + 2, info)
        {
            verb_idx = Some((i, info));
            break;
        }
        if let Some(info) = classify_speech_verb(toks[i].core) {
            if !ends_comma_or_colon && (!info.strict || i + 1 != toks.len()) {
                continue;
            }
            if valid_pre_tag_tail(para, &toks, i + 1, info) {
                verb_idx = Some((i, info));
                break;
            }
        }
    }

    let (v_idx, info) = verb_idx?;
    if has_negation_before(&toks, v_idx) {
        return None;
    }
    let tone = info.tone.combine(tone_from_tag_text(sent));

    // Locate the subject before `v_idx`.
    let mut s_end = v_idx;
    while s_end > 0
        && is_adverb_modifier(toks[s_end - 1].core)
        && toks[s_end - 1].trail_punct.is_empty()
    {
        s_end -= 1;
    }

    // Skip optional comma-delimited parenthetical (`Elena, smiling faintly, said,`)
    if s_end > 0 && toks[s_end - 1].trail_punct.contains(',') {
        let mut p = s_end - 1;
        let mut found_open = None;
        while p > 0 {
            p -= 1;
            if toks[p].trail_punct.contains(',') {
                found_open = Some(p + 1);
                break;
            }
        }
        if let Some(open) = found_open {
            s_end = open;
        }
    }

    if s_end == 0 {
        return None;
    }

    // Case A: Direct `<Name>` immediately before verb (`Elena said,`, `Marcus heard Elena whisper,`)
    if let Some((name_start, name)) = match_name_backward(para, &toks, s_end - 1) {
        let ambiguous = is_compound_subject(para, &toks, name_start, s_end - 1);
        return Some(TagMatch {
            speaker: (!ambiguous).then(|| name.to_owned()),
            pronoun: None,
            tone,
            range: sent_start..pre_end,
            continues_quote: false,
            ambiguous,
        });
    }

    // Case B: Pronoun directly before verb (`she whispered,`)
    if let Some(pron) = pronoun_from_subject(toks[s_end - 1].core) {
        return Some(TagMatch {
            speaker: None,
            pronoun: Some(pron),
            tone,
            range: sent_start..pre_end,
            continues_quote: false,
            ambiguous: false,
        });
    }

    // Case C: Coordinated action + speech verb (`Elena turned to Marcus and whispered,`)
    if matches!(
        toks[s_end - 1].core.to_ascii_lowercase().as_str(),
        "and" | "then" | "but"
    ) {
        // Walk from start of clause skipping leading adverbials / prepositional intro (`After a pause,`, `Then`).
        let mut c = 0usize;
        if let Some(comma_pos) = toks[..s_end - 1]
            .iter()
            .position(|t| t.trail_punct.contains(','))
            && comma_pos <= 4
        {
            // Only skip intro phrase if first token is not a proper name.
            if match_name_forward(para, &toks, 0).is_none()
                && pronoun_from_subject(toks[0].core).is_none()
            {
                c = comma_pos + 1;
            }
        }
        while c < s_end - 1 && is_adverb_modifier(toks[c].core) {
            c += 1;
        }
        if c < s_end - 1 {
            if let Some((name_end, name)) = match_name_forward(para, &toks, c) {
                let ambiguous = is_compound_subject(para, &toks, c, name_end - 1);
                return Some(TagMatch {
                    speaker: (!ambiguous).then(|| name.to_owned()),
                    pronoun: None,
                    tone,
                    range: sent_start..pre_end,
                    continues_quote: false,
                    ambiguous,
                });
            }
            if let Some(pron) = pronoun_from_subject(toks[c].core) {
                return Some(TagMatch {
                    speaker: None,
                    pronoun: Some(pron),
                    tone,
                    range: sent_start..pre_end,
                    continues_quote: false,
                    ambiguous: false,
                });
            }
        }
    }

    // Unnamed pre-quote tag (e.g. `The captain whispered,`) -> keep tag range & tone, speaker=None.
    Some(TagMatch {
        speaker: None,
        pronoun: None,
        tone,
        range: sent_start..pre_end,
        continues_quote: false,
        ambiguous: false,
    })
}

/// Verify that every token between a pre-quote speech verb and the opening quote is
/// only an allowed addressee, adverb, or short prepositional modifier (never `called it a "miracle"`).
fn valid_pre_tag_tail(para: &str, toks: &[Tok<'_>], tail_start: usize, info: VerbInfo) -> bool {
    let mut i = tail_start;
    if i >= toks.len() {
        return true;
    }

    // Optional direct addressee right after addressee-taking verb (`told Marcus`, `asked him`)
    if info.takes_addressee {
        if is_object_pronoun(toks[i].core) {
            i += 1;
        } else if let Some((end, _)) = match_name_forward(para, toks, i) {
            i = end;
        }
    }

    while i < toks.len() {
        let w = toks[i].core;
        if is_adverb_modifier(w) {
            i += 1;
            continue;
        }
        if is_preposition(w) {
            i += 1;
            // Consume short prepositional object (up to 4 tokens: `a low voice`, `Marcus`, `her breath`)
            let mut obj_len = 0usize;
            while i < toks.len() && obj_len < 4 {
                if is_preposition(toks[i].core) {
                    break;
                }
                i += 1;
                obj_len += 1;
            }
            if obj_len == 0 {
                return false;
            }
            continue;
        }
        // Reject unexpected direct objects (`it`, `a`, `the`, nouns) between verb and quote!
        return false;
    }

    true
}
