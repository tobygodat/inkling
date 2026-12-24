//! Paired, nested, multi-paragraph and interrupted quotations.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum QuoteKind {
    CurlyDouble,
    StraightDouble,
    Guillemet,
    CurlySingle,
}

impl QuoteKind {
    pub(super) fn opens_with(self, s: &str) -> bool {
        let first = s.trim_start().chars().next();
        match self {
            Self::CurlyDouble => first == Some('“'),
            Self::StraightDouble => first == Some('"'),
            Self::Guillemet => first == Some('«'),
            Self::CurlySingle => first == Some('‘'),
        }
    }
}

#[derive(Clone, Debug)]
pub(super) struct RawQuote {
    pub(super) kind: QuoteKind,
    pub(super) start: usize,
    pub(super) end: usize,
    pub(super) end_punct: Option<char>,
    pub(super) ambiguous: bool,
    pub(super) unclosed: bool,
}

fn leading_contraction_after_single_quote(rest: &str) -> bool {
    let mut chars = rest.chars();
    let Some(first) = chars.next() else {
        return true;
    };
    if first.is_ascii_digit() {
        return true;
    }
    let word: String = rest.chars().take_while(|c| c.is_alphabetic()).collect();
    matches!(
        word.to_ascii_lowercase().as_str(),
        "tis"
            | "twas"
            | "twere"
            | "twill"
            | "twould"
            | "em"
            | "cause"
            | "til"
            | "bout"
            | "round"
            | "neath"
            | "mid"
            | "gainst"
            | "n"
            | "s"
            | "t"
            | "d"
            | "ll"
            | "re"
            | "ve"
            | "m"
    )
}

fn last_inner_punct(s: &str) -> Option<char> {
    for ch in s.chars().rev() {
        if ch.is_whitespace() || matches!(ch, '”' | '’' | '"' | '\'' | '»' | ')' | ']') {
            continue;
        }
        return matches!(ch, '.' | ',' | '?' | '!' | '…' | '—' | '–' | ';' | ':').then_some(ch);
    }
    None
}

fn is_open_context(prev: Option<char>) -> bool {
    match prev {
        None => true,
        Some(c) => c.is_whitespace() || matches!(c, '(' | '[' | '—' | '–' | ':' | ',' | ';' | '/'),
    }
}

fn is_close_context(next: Option<char>) -> bool {
    match next {
        None => true,
        Some(c) => {
            c.is_whitespace()
                || matches!(
                    c,
                    '.' | ','
                        | ';'
                        | ':'
                        | '!'
                        | '?'
                        | '…'
                        | '—'
                        | '–'
                        | ')'
                        | ']'
                        | '”'
                        | '"'
                        | '»'
                )
        }
    }
}

fn has_later_punct_single_close(rest: &str) -> bool {
    let mut prev: Option<char> = None;
    let chars: Vec<(usize, char)> = rest.char_indices().collect();
    for (idx, &(_, ch)) in chars.iter().enumerate() {
        let next = chars.get(idx + 1).map(|&(_, c)| c);
        if ch == '’'
            && is_close_context(next)
            && prev.is_some_and(|p| matches!(p, ',' | '.' | '?' | '!' | '…' | '—' | ';'))
        {
            return true;
        }
        prev = Some(ch);
    }
    false
}

pub(super) fn parse_quotes(
    para: &str,
    open_from_before: Option<QuoteKind>,
    next_para_first_char: Option<char>,
    mid_paragraph_continuation: bool,
) -> Vec<RawQuote> {
    let chars: Vec<(usize, char)> = para.char_indices().collect();
    let mut quotes = Vec::new();
    let mut active: Option<(QuoteKind, usize, usize, bool)> =
        open_from_before.map(|k| (k, 0, 1, false));

    for (idx, &(byte_idx, ch)) in chars.iter().enumerate() {
        let prev = idx.checked_sub(1).map(|j| chars[j].1);
        let next = chars.get(idx + 1).map(|&(_, c)| c);
        let after_byte = byte_idx + ch.len_utf8();

        if let Some((kind, start, depth, ambiguous)) = active {
            match kind {
                QuoteKind::CurlyDouble => {
                    if ch == '“' {
                        active = Some((kind, start, depth + 1, true));
                    } else if ch == '”' {
                        if depth > 1 {
                            active = Some((kind, start, depth - 1, true));
                        } else {
                            let end_punct = last_inner_punct(&para[start..byte_idx]);
                            quotes.push(RawQuote {
                                kind,
                                start,
                                end: after_byte,
                                end_punct,
                                ambiguous,
                                unclosed: false,
                            });
                            active = None;
                        }
                    }
                }
                QuoteKind::Guillemet => {
                    if ch == '«' {
                        active = Some((kind, start, depth + 1, true));
                    } else if ch == '»' {
                        if depth > 1 {
                            active = Some((kind, start, depth - 1, true));
                        } else {
                            let end_punct = last_inner_punct(&para[start..byte_idx]);
                            quotes.push(RawQuote {
                                kind,
                                start,
                                end: after_byte,
                                end_punct,
                                ambiguous,
                                unclosed: false,
                            });
                            active = None;
                        }
                    }
                }
                QuoteKind::StraightDouble => {
                    if ch == '"' {
                        let opening_shaped =
                            is_open_context(prev) && next.is_some_and(|c| !c.is_whitespace());
                        let closing_shaped =
                            prev.is_some_and(|c| !c.is_whitespace()) && is_close_context(next);
                        if opening_shaped && !closing_shaped {
                            // Nested straight double quote inside straight double quote -> ambiguous!
                            active = Some((kind, start, depth + 1, true));
                        } else if depth > 1 {
                            active = Some((kind, start, depth - 1, true));
                        } else {
                            let end_punct = last_inner_punct(&para[start..byte_idx]);
                            quotes.push(RawQuote {
                                kind,
                                start,
                                end: after_byte,
                                end_punct,
                                ambiguous,
                                unclosed: false,
                            });
                            active = None;
                        }
                    }
                }
                QuoteKind::CurlySingle => {
                    if ch == '‘' {
                        let rest = &para[after_byte..];
                        if is_open_context(prev) && !leading_contraction_after_single_quote(rest) {
                            active = Some((kind, start, depth + 1, true));
                        }
                    } else if ch == '’' && is_close_context(next) {
                        // Avoid closing on plural possessive like `boys’ coats` when a true
                        // punctuated closing quote exists later in the paragraph.
                        let is_possessive_s = prev.is_some_and(|p| p == 's' || p == 'S')
                            && next.is_some_and(char::is_whitespace)
                            && has_later_punct_single_close(&para[after_byte..]);
                        if !is_possessive_s {
                            if depth > 1 {
                                active = Some((kind, start, depth - 1, true));
                            } else {
                                let end_punct = last_inner_punct(&para[start..byte_idx]);
                                quotes.push(RawQuote {
                                    kind,
                                    start,
                                    end: after_byte,
                                    end_punct,
                                    ambiguous,
                                    unclosed: false,
                                });
                                active = None;
                            }
                        }
                    }
                }
            }
            continue;
        }

        // Not currently inside a quote: check for opening quote
        match ch {
            '“' => {
                active = Some((QuoteKind::CurlyDouble, byte_idx, 1, false));
            }
            '«' => {
                active = Some((QuoteKind::Guillemet, byte_idx, 1, false));
            }
            '"' => {
                let is_inch = prev.is_some_and(|c| c.is_ascii_digit());
                if !is_inch && is_open_context(prev) && next.is_some_and(|c| !c.is_whitespace()) {
                    active = Some((QuoteKind::StraightDouble, byte_idx, 1, false));
                }
            }
            '‘' => {
                let rest = &para[after_byte..];
                if is_open_context(prev) && !leading_contraction_after_single_quote(rest) {
                    active = Some((QuoteKind::CurlySingle, byte_idx, 1, false));
                }
            }
            _ => {}
        }
    }

    if let Some((kind, start, depth, ambiguous)) = active {
        let next_continues = match (kind, next_para_first_char) {
            (QuoteKind::CurlyDouble, Some('“')) => true,
            (QuoteKind::StraightDouble, Some('"')) => true,
            (QuoteKind::Guillemet, Some('«')) => true,
            (QuoteKind::CurlySingle, Some('‘')) => true,
            _ => mid_paragraph_continuation,
        };
        let end_punct = last_inner_punct(&para[start..]);
        quotes.push(RawQuote {
            kind,
            start,
            end: para.len(),
            end_punct,
            ambiguous: ambiguous || depth > 1 || !next_continues,
            unclosed: next_continues,
        });
    }

    quotes
}
