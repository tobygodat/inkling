//! UTF-16 positions, paragraph boundaries and scene breaks.

use std::ops::Range;

pub(super) struct Utf16Map<'a> {
    pub(super) text: &'a str,
    u16_to_byte: Vec<Option<usize>>,
    byte_to_u16: Vec<usize>,
}

impl<'a> Utf16Map<'a> {
    pub(super) fn new(text: &'a str) -> Self {
        let mut u16_to_byte = Vec::with_capacity(text.len() + 1);
        let mut byte_to_u16 = vec![0; text.len() + 1];
        let mut u16_pos = 0usize;
        for (byte_idx, ch) in text.char_indices() {
            let len_u8 = ch.len_utf8();
            let len_u16 = ch.len_utf16();
            for slot in &mut byte_to_u16[byte_idx..byte_idx + len_u8] {
                *slot = u16_pos;
            }
            u16_to_byte.push(Some(byte_idx));
            if len_u16 == 2 {
                u16_to_byte.push(None);
            }
            u16_pos += len_u16;
        }
        byte_to_u16[text.len()] = u16_pos;
        u16_to_byte.push(Some(text.len()));
        Self {
            text,
            u16_to_byte,
            byte_to_u16,
        }
    }

    fn u16_len(&self) -> usize {
        self.u16_to_byte.len().saturating_sub(1)
    }

    fn byte_to_u16(&self, byte_idx: usize) -> usize {
        self.byte_to_u16
            .get(byte_idx)
            .copied()
            .unwrap_or_else(|| self.u16_len())
    }

    pub(super) fn byte_range_to_u16(&self, range: Range<usize>) -> Range<usize> {
        self.byte_to_u16(range.start)..self.byte_to_u16(range.end)
    }

    pub(super) fn slice_u16(&self, range: Range<usize>) -> Option<&'a str> {
        if range.start > range.end || range.end > self.u16_len() {
            return None;
        }
        let start = self.u16_to_byte[range.start]?;
        let end = self.u16_to_byte[range.end]?;
        self.text.get(start..end)
    }
}

pub(super) fn slice_str_u16(s: &str, range: Range<usize>) -> Option<&str> {
    if range.start > range.end {
        return None;
    }
    let mut u16_pos = 0usize;
    let mut start_byte = if range.start == 0 { Some(0) } else { None };
    let mut end_byte = if range.end == 0 { Some(0) } else { None };
    for (byte_idx, ch) in s.char_indices() {
        if u16_pos == range.start {
            start_byte = Some(byte_idx);
        }
        if u16_pos == range.end {
            end_byte = Some(byte_idx);
            break;
        }
        u16_pos += ch.len_utf16();
    }
    if u16_pos == range.start && start_byte.is_none() {
        start_byte = Some(s.len());
    }
    if u16_pos == range.end && end_byte.is_none() {
        end_byte = Some(s.len());
    }
    s.get(start_byte?..end_byte?)
}

pub(super) fn is_line_break_char(c: char) -> bool {
    matches!(c, '\n' | '\r' | '\u{2028}' | '\u{2029}' | '\u{fffc}')
}

fn is_single_ornament(c: char) -> bool {
    matches!(
        c,
        '#' | '*'
            | '~'
            | '§'
            | '⁂'
            | '❖'
            | '❦'
            | '❧'
            | '✦'
            | '✧'
            | '★'
            | '☆'
            | '◆'
            | '◇'
            | '◊'
            | '※'
            | '†'
            | '‡'
            | '•'
    )
}

fn is_divider_char(c: char) -> bool {
    is_single_ornament(c)
        || matches!(
            c,
            '-' | '–' | '—' | '_' | '=' | '·' | '∙' | '◦' | '‖' | '│' | '─' | '━' | '═'
        )
}

fn is_scene_break_line(line: &str) -> bool {
    let trimmed = line.trim();
    if trimmed.is_empty() || trimmed.chars().any(char::is_alphanumeric) {
        return false;
    }
    let mut count = 0usize;
    let mut first = None;
    for ch in trimmed.chars() {
        if ch.is_whitespace() {
            continue;
        }
        if !is_divider_char(ch) {
            return false;
        }
        if first.is_none() {
            first = Some(ch);
        }
        count += 1;
    }
    match (count, first) {
        (0, _) => false,
        (1, Some(ch)) => is_single_ornament(ch),
        _ => true,
    }
}

fn count_line_breaks(s: &str) -> usize {
    let mut count = 0;
    let mut chars = s.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '\r' {
            if chars.peek() == Some(&'\n') {
                chars.next();
            }
            count += 1;
        } else if matches!(c, '\n' | '\u{2029}') {
            count += 1;
        }
    }
    count
}

pub(super) fn gap_has_paragraph_break(gap: &str) -> bool {
    gap.chars().any(is_line_break_char)
}

pub(super) fn gap_has_scene_break(gap: &str) -> bool {
    if count_line_breaks(gap) >= 3 {
        return true;
    }
    gap.split(['\n', '\r', '\u{2029}', '\u{fffc}'])
        .any(is_scene_break_line)
}

fn before_ends_with_scene_break(before: &str) -> bool {
    if before.is_empty() {
        return false;
    }
    let mut trailing_newlines = 0usize;
    let mut seen_non_break = false;
    for line in before.split(['\n', '\u{2029}', '\u{fffc}']).rev() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            trailing_newlines += 1;
            continue;
        }
        if is_scene_break_line(trimmed) {
            return true;
        }
        seen_non_break = true;
        break;
    }
    seen_non_break && trailing_newlines >= 3
}

pub(super) fn after_starts_with_scene_break(after: &str) -> bool {
    if after.is_empty() {
        return false;
    }
    let mut leading_newlines = 0usize;
    let mut seen_non_break = false;
    for line in after.split(['\n', '\u{2029}', '\u{fffc}']) {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            leading_newlines += 1;
            continue;
        }
        if is_scene_break_line(trimmed) {
            return true;
        }
        seen_non_break = true;
        break;
    }
    seen_non_break && leading_newlines >= 3
}

pub(super) fn last_prose_paragraph(text: &str) -> Option<&str> {
    if before_ends_with_scene_break(text) {
        return None;
    }
    for line in text.split(['\n', '\u{2029}', '\u{fffc}']).rev() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if is_scene_break_line(trimmed) {
            return None;
        }
        return Some(line);
    }
    None
}

pub(super) fn first_prose_paragraphs(text: &str) -> Vec<&str> {
    let mut out = Vec::new();
    if after_starts_with_scene_break(text) {
        return out;
    }
    let mut blank_run = 0usize;
    for line in text.split(['\n', '\u{2029}', '\u{fffc}']) {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            if !out.is_empty() {
                blank_run += 1;
                if blank_run >= 2 {
                    break;
                }
            }
            continue;
        }
        if is_scene_break_line(trimmed) {
            break;
        }
        blank_run = 0;
        out.push(line);
        if out.len() >= 4 {
            break;
        }
    }
    out
}

#[derive(Clone, Copy, Debug)]
pub(super) struct ParagraphSlice {
    pub(super) start: usize,
    pub(super) end: usize,
    pub(super) scene_break_before: bool,
    pub(super) scene_break_after: bool,
}

pub(super) fn split_paragraphs(text: &str) -> Vec<ParagraphSlice> {
    let mut raw_lines = Vec::new();
    let mut offset = 0usize;
    for part in text.split_inclusive(['\n', '\r', '\u{2028}', '\u{2029}', '\u{fffc}']) {
        let end = offset + part.len();
        let body = part.trim_end_matches(is_line_break_char);
        let body_end = offset + body.len();
        raw_lines.push((offset, body_end, end, body));
        offset = end;
    }
    if offset < text.len() {
        raw_lines.push((offset, text.len(), text.len(), &text[offset..]));
    }

    let mut paras: Vec<ParagraphSlice> = Vec::new();
    let mut pending_scene_break = false;
    let mut blank_run = 0usize;

    for (start, body_end, _line_end, body) in raw_lines {
        let trimmed = body.trim();
        if trimmed.is_empty() {
            blank_run += 1;
            if blank_run >= 2 {
                pending_scene_break = true;
                if let Some(last) = paras.last_mut() {
                    last.scene_break_after = true;
                }
            }
            continue;
        }
        if is_scene_break_line(trimmed) {
            pending_scene_break = true;
            if let Some(last) = paras.last_mut() {
                last.scene_break_after = true;
            }
            blank_run = 0;
            continue;
        }
        paras.push(ParagraphSlice {
            start,
            end: body_end,
            scene_break_before: pending_scene_break,
            scene_break_after: false,
        });
        pending_scene_break = false;
        blank_run = 0;
    }

    paras
}
