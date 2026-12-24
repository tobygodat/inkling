//! Differential comparison driver for Inkling's narration text engine:
//! runs Rust (`inkling_books::narration` + exact `ffi/src/narration.rs` mapping)
//! and Blood (`books.narration_reading`) on the same reader-sized passages from
//! public-domain text (cast on/off, with/without pronunciations) and random hostile
//! inputs, counting mismatches in every field across up to 4 parallel workers, plus
//! measuring release speed per passage.

use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Instant;

use inkling_books::narration;
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq)]
struct RustSpan {
    start: u32,
    end: u32,
    spoken_start: u32,
    spoken_end: u32,
    verbatim: bool,
}

#[derive(Clone, Debug)]
struct RustPhrase {
    spoken: String,
    spans: Vec<RustSpan>,
    speaker: Option<String>,
    pace_bits: u32,
    gain_bits: u32,
    pause_ms: u32,
}

// ---------------------------------------------------------------------------
// Where Blood is meant to differ, all of it. Anything else fails.
//
// 1. "Ay" is read "Aye".                                                        -> `say_aye`
// 2. A take holds 300, not 210, so fewer sentences are split, and one that must
//    be is split elsewhere. Digits and capitals cost more, so as many fit as
//    before. No sentence, line or speaker boundary may move.                    -> `same_boundaries`
//    A take of marks alone is dropped by both, and so is a single character longer
//    than a take, so in odd text either may differ.                             -> `heard`
// 3. Pauses have new lengths. Each of Rust's may only become one of those
//    listed beside it.                                                          -> `PAUSES`
// 4. Pace, gain and the pause depend on how long a take and its neighbours are, so
//    they are only compared, pace and gain bit for bit, where all three are the same.
//
// Who speaks in a book with a cast comes from `books.narration.scene`, which Rust doesn't have.
// `narration_reading` still finds speakers as Rust does, and that is compared here.
// ---------------------------------------------------------------------------

const OLD_LIMIT: usize = 210;
const NEW_LIMIT: usize = 300;

/// Allowed only where the next take doesn't open with a quote mark.
const TELLING_AFTER_QUOTE: (&[u32], &[u32]) = (&[320, 370], &[760, 940, 1040]);

const PAUSES: &[(&[u32], &[u32], &str)] = &[
    (&[950, 1000], &[1500], "a new scene"),
    (&[120, 125, 130, 135, 145], &[180], "a quote and its tag"),
    (&[105], &[120, 410], "no mark; 410 where a quote without a full stop is followed by a new sentence"),
    (&[170], &[120, 200, 410], "a comma or dash; 120 for no mark at the end of the text; 410 as above"),
    (&[205], &[260, 410], "a semicolon or colon; 410 as above"),
    (&[280], &[330, 410, 560], "a sentence after a tag; it was hurried, and is now like any other"),
    (&[300, 310], &[330, 480, 560], "two short sentences; 480 after an ellipsis; 560 between quote and telling"),
    (&[340, 355, 365], &[330, 410, 480, 560], "a sentence; as above"),
    (&[410], &[480, 560, 760, 1040], "an ellipsis; 560 between quote and telling; or a paragraph as below"),
    (&[320, 370], &[500, 600, 660], "a reply, by how much is said"),
    (TELLING_AFTER_QUOTE.0, TELLING_AFTER_QUOTE.1, "not a reply but telling with a quote further on, now timed as a paragraph"),
    (&[475, 520], &[940], "a paragraph"),
    (&[555], &[1040], "a solemn paragraph"),
    (&[325, 350], &[760, 1040], "an urgent paragraph; 1040 if it is solemn too"),
    (&[590], &[760, 1040], "a paragraph that trails off; 760 for a reply"),
];

fn core(word: &str) -> &str {
    word.trim_matches(|c: char| !c.is_alphanumeric())
}

fn say_aye(phrase: &mut narration::Phrase, original: &[u16]) {
    let spoken = phrase.spoken.encode_utf16().collect::<Vec<_>>();
    let mut out: Vec<u16> = Vec::new();
    let mut from = 0;
    for span in &mut phrase.spans {
        out.extend(&spoken[from..span.spoken.start]);
        from = span.spoken.end;
        let mut word = String::from_utf16_lossy(&spoken[span.spoken.clone()]);
        let printed = String::from_utf16_lossy(&original[span.source.clone()]);
        if word == printed && matches!(core(&word), "Ay" | "ay") {
            word = word.replacen("ay", "aye", 1).replacen("Ay", "Aye", 1);
        }
        let start = out.len();
        out.extend(word.encode_utf16());
        span.spoken = start..out.len();
    }
    out.extend(&spoken[from..]);
    phrase.spoken = String::from_utf16_lossy(&out);
}

fn cost(text: &str, digit: usize, capital: usize) -> usize {
    text.chars()
        .map(|c| if c.is_ascii_digit() { digit } else if c.is_ascii_uppercase() { capital } else { c.len_utf16() })
        .sum()
}

/// Exact mapping from `ffi/src/narration.rs::narration_reading`.
fn rust_narration_reading(
    text: &str,
    before: &str,
    after: &str,
    cast: bool,
    readings: &HashMap<String, String>,
) -> Vec<RustPhrase> {
    let mut phrases = narration::with_pronunciations(text, readings);
    let original = text.encode_utf16().collect::<Vec<_>>();
    phrases.iter_mut().for_each(|p| say_aye(p, &original));
    narration::performance::direct(text, before, after, phrases, cast)
        .into_iter()
        .map(|part| {
            let spoken = part.phrase.spoken.encode_utf16().collect::<Vec<_>>();
            let mut spans = Vec::with_capacity(part.phrase.spans.len());
            for span in part.phrase.spans {
                let source = &original[span.source.clone()];
                let uttered = &spoken[span.spoken.clone()];
                let mut mapping = RustSpan {
                    start: span.source.start as u32,
                    end: span.source.end as u32,
                    spoken_start: span.spoken.start as u32,
                    spoken_end: span.spoken.end as u32,
                    verbatim: source == uttered,
                };
                if !mapping.verbatim {
                    let punctuation = |(l, r): &(&u16, &u16)| {
                        l == r
                            && char::from_u32(**l as u32)
                                .is_some_and(|c| "“”‘’\"'()[]«».,:;?!…—–".contains(c))
                    };
                    let lead = source.iter().zip(uttered).take_while(punctuation).count() as u32;
                    let trail = source
                        .iter()
                        .rev()
                        .zip(uttered.iter().rev())
                        .take_while(punctuation)
                        .count() as u32;
                    if lead + trail < source.len().min(uttered.len()) as u32 {
                        if lead != 0 {
                            spans.push(RustSpan {
                                end: mapping.start + lead,
                                spoken_end: mapping.spoken_start + lead,
                                verbatim: true,
                                ..mapping
                            });
                            mapping.start += lead;
                            mapping.spoken_start += lead;
                        }
                        if trail != 0 {
                            spans.push(RustSpan {
                                end: mapping.end - trail,
                                spoken_end: mapping.spoken_end - trail,
                                ..mapping
                            });
                            mapping.start = mapping.end - trail;
                            mapping.spoken_start = mapping.spoken_end - trail;
                            mapping.verbatim = true;
                        }
                    }
                }
                spans.push(mapping);
            }
            RustPhrase {
                spoken: part.phrase.spoken,
                spans,
                speaker: part.speaker,
                pace_bits: part.pace.to_bits(),
                gain_bits: part.gain_db.to_bits(),
                pause_ms: part.pause_ms,
            }
        })
        .collect()
}

#[derive(Serialize, Clone)]
struct CaseInput {
    text: String,
    before: String,
    after: String,
    cast: bool,
    readings: HashMap<String, String>,
}

#[derive(Deserialize)]
struct BloodPhraseJson {
    spoken: String,
    spans: Vec<(u32, u32, u32, u32, bool)>,
    speaker: Option<String>,
    pace_bits: u32,
    gain_bits: u32,
    pause_ms: u32,
}

#[derive(Deserialize)]
struct BloodBatchOut {
    elapsed_ns: u64,
    results: Vec<Vec<BloodPhraseJson>>,
}

#[derive(Default, Debug)]
struct MismatchCounts {
    passages: usize,
    phrases_rust: usize,
    phrases_blood: usize,
    words: usize,
    boundaries: usize,
    speaker: usize,
    pace: usize,
    gain: usize,
    pause: usize,
    /// The same take on both sides, and between the same takes.
    same: usize,
    alike: usize,
    joined: usize,
    marks: usize,
    ayes: usize,
    pauses: std::collections::BTreeMap<(u32, u32), usize>,
    rust_ns: u128,
    blood_ns: u128,
    samples: Vec<String>,
}

impl MismatchCounts {
    fn total_mismatches(&self) -> usize {
        self.words + self.boundaries + self.speaker + self.pace + self.gain + self.pause
    }

    fn merge(&mut self, other: MismatchCounts) {
        self.passages += other.passages;
        self.phrases_rust += other.phrases_rust;
        self.phrases_blood += other.phrases_blood;
        self.words += other.words;
        self.boundaries += other.boundaries;
        self.speaker += other.speaker;
        self.pace += other.pace;
        self.gain += other.gain;
        self.pause += other.pause;
        self.same += other.same;
        self.alike += other.alike;
        self.joined += other.joined;
        self.marks += other.marks;
        self.ayes += other.ayes;
        for (k, n) in other.pauses {
            *self.pauses.entry(k).or_default() += n;
        }
        self.rust_ns += other.rust_ns;
        self.blood_ns += other.blood_ns;
        for s in other.samples {
            self.sample(s);
        }
    }

    fn sample(&mut self, s: String) {
        if self.samples.len() < 15 {
            self.samples.push(s);
        }
    }
}

struct Rng(u64);
impl Rng {
    fn next_u64(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }
    fn range(&mut self, n: usize) -> usize {
        if n == 0 { 0 } else { (self.next_u64() as usize) % n }
    }
    fn coin(&mut self) -> bool {
        (self.next_u64() & 1) == 1
    }
}

fn seed(usual: u64) -> u64 {
    std::env::var("SEED").map_or(usual, |s| s.parse().expect("SEED must be u64"))
}

fn default_readings() -> HashMap<String, String> {
    [
        ("Bennet", "Beh-nit"),
        ("Mr. Bennet", "Mister Beh-nit"),
        ("Bingley", "Bing-lee"),
        ("Darcy", "Dar-see"),
        ("Netherfield", "Neth-er-feeld"),
        ("Elizabeth", "Eh-liz-uh-beth"),
        ("Lizzy", "Liz-ee"),
        ("Wickham", "Wick-um"),
        ("Pemberley", "Pem-ber-lee"),
        ("Hertfordshire", "Hart-ford-sheer"),
        ("Meryton", "Mer-ih-tun"),
        ("Longbourn", "Long-born"),
        ("Lady Catherine", "Lay-dee Kath-rin"),
        ("de Bourgh", "duh Burg"),
        ("A.P.I.", "ay pee eye"),
        ("Caoimhe", "Keeva"),
        ("Aoife", "Eefa"),
        ("C++", "C plus plus"),
        ("SQL", "sequel"),
        ("ΣΟΣ", "sos"),
        ("İstanbul", "Is-tan-bool"),
        ("Ann Lee", "An Lee"),
        ("Ann", "Anne"),
    ]
    .into_iter()
    .map(|(k, v)| (k.to_string(), v.to_string()))
    .collect()
}

/// Cut public-domain text into reader-sized passages (~1,200-1,800 chars, with real `before`/`after`
/// context, plus mid-paragraph boundary cuts) so 100% of the text is covered.
fn cut_public_domain_passages(corpus: &str) -> Vec<(String, String, String)> {
    let lines: Vec<&str> = corpus.lines().collect();
    let mut passages = Vec::new();
    let mut i = 0usize;
    let mut prev_tail = String::new();
    let mut chunk_idx = 0usize;

    while i < lines.len() {
        let mut buf = String::new();
        let start_i = i;
        let target_len = 1200 + (chunk_idx % 5) * 150;
        while i < lines.len() && (buf.len() < target_len || i == start_i) {
            if !buf.is_empty() {
                buf.push('\n');
            }
            buf.push_str(lines[i]);
            i += 1;
        }
        // Build `after` context from up to 3 following lines.
        let mut after = String::new();
        for j in i..(i + 3).min(lines.len()) {
            after.push('\n');
            after.push_str(lines[j]);
        }

        // Every 7th passage, also exercise a mid-paragraph split across `before` / `text` / `after`.
        if chunk_idx % 7 == 3 && buf.len() > 300 {
            let cut1 = buf.floor_char_boundary(buf.len() / 3);
            let cut2 = buf.floor_char_boundary((buf.len() * 2) / 3);
            if cut1 > 0 && cut2 > cut1 && cut2 < buf.len() {
                passages.push((buf[cut1..cut2].to_string(), buf[..cut1].to_string(), buf[cut2..].to_string()));
            }
        }

        let before = if prev_tail.is_empty() {
            String::new()
        } else {
            format!("{prev_tail}\n")
        };
        // Keep last 2 lines for next passage's `before`.
        let tail_start = i.saturating_sub(2);
        prev_tail = lines[tail_start..i].join("\n");

        passages.push((buf, before, after));
        chunk_idx += 1;
    }
    passages
}

fn generate_hostile_cases(rng: &mut Rng, readings: &HashMap<String, String>) -> Vec<CaseInput> {
    let mut cases = Vec::new();

    // 1. Targeted hostile edge cases (emoji ZWJ, flags, Zalgo combining marks, unbalanced quotes,
    //    no-space super-long tokens, Devanagari/Hangul graphemes, Greek Sigma, dotted İ,
    //    control/hidden format chars, nested quotes, numbers/dates/money/citations/URLs).
    let targeted: Vec<(String, &str, &str)> = vec![
        ("👨‍👩‍👧‍👦".repeat(120), "", ""),
        ("👩🏽‍🔬🇺🇸🇬🇧🇯🇵❤️‍🔥".repeat(80), "", ""),
        (format!("a{}", "\u{0301}".repeat(260)), "", ""),
        ("a\u{0301}🌊".repeat(180), "", ""),
        ("हिन्दीक\u{094D}षत्र".repeat(90), "", ""),
        ("\u{1100}\u{1161}\u{11A8}\u{AC00}\u{11A8}".repeat(100), "", ""),
        ("“Unclosed quote without end “nested “deeply and then ‘single ’s boys’ coats’".into(), "Elena said, “Opening", "” she whispered."),
        (format!("‘{}’ Elena said.", "boys’ ".repeat(200)), "", ""),
        ("“Wait—Caoimhe!”—Aoife cried—“Caoimhe—stop!” ".repeat(30), "", ""),
        ("ΣΟΣ ΣΟ ΣΑ İstanbul İ. A.P.I. Dr. J. R. Bell Jr. St. Peter No. 42 Fig. 3 pp. 10 Jan. 2, 2024 6:15 a.m. 2024-02-29 1900-02-29 $1,250.50 £1.01 €0.25 $1.5 million +−5.2% Chapter XIV 1.\tItem • Bullet".into(), "", ""),
        ("Word\u{0000}\u{0007}\u{001f}\u{007f}\u{0085}\u{009f}\u{00ad}\u{200b}\u{2060}\u{2063}\u{feff}\u{200e}\u{200f}[1, 2–4; 99] [1972] [1234] https://example.org/a?b=1. Next\u{2028}Line\u{2029}Obj\u{fffc}End".into(), "", ""),
        ("Supercalifragilisticexpialidocious0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".repeat(25), "", ""),
        (format!("“{}” Elena whispered.", "far ".repeat(150)), "", "\n\n* * *\n\nMorning."),
        ("\"a\" \"b\" \"c \"d\" e\" 5\" tall \"f\" ".repeat(80), "Marcus shouted:\n\n", "\n\n“Run!”"),
        ("+1.\tSigned list item. 999999999999999999999999 18446744073709551615 007 007.05 .5 $0.00 $1.00 £0.01 £0.02 €1.01".into(), "", ""),
        // Exhaustive numbers, dates, times, money, ordinals, Roman numerals, abbreviations
        ("0 00 000 1,000,000,000,000 1,23 1,234,56 .0 0. 1. 1.0000000000000000 12:00 0:00 00:00 13:00 13:00pm 12:59am 0:00am 24:00 12:60 5pm 0pm 13pm 2000-02-29 2100-02-29 0000-01-01 1999-12-31 2005 2009 2010 1900 1000 1st 2nd 3rd 4th 11th 12th 13th 21st 22nd 23rd 111th 112th 113th 1nd 11st +$5 -$5 −$5 +-5 $ $. $.5 $.50 $.500 $0 $1 $2 £0.01 £0.02 £1.01 €1.01 Chapter I Chapter IV Chapter IX Chapter XLII Chapter MCMXCIX Chapter MMMCMXCIX Chapter MMMM".into(), "", ""),
        // Exhaustive quotes, contractions, guillemets, parenthetical pre-tags, coordinated pre-tags, phrasal & dash verbs, self-ref pronouns, delivery tones
        ("«Bonjour,» Elena, smiling faintly, said, «Comment ça va?» After a pause, Marcus turned to Elena and blurted out, “RUN! STOP RIGHT NOW?!” (Aside note.) ‘Tis ’90s and ‘Come here,’ Renée called out. “Wait”—Elena paused—“no…” Ava shook her head. “Quiet,” she breathed softly in a whisper. Dr. House laughed cheerfully. FBI NASA XVIII. Mr. Bell nodded his head. “Indeed,” he replied gravely.".into(), "He exhaled and fell silent.\n", "\n\n§\n\nMorning broke."),
        // Very long hostile no-space & long-line stress (10,000+ bytes)
        ("a\u{0301}\u{0308}🌊👨‍👩‍👧‍👦🇺🇸🇬🇧".repeat(400), "", ""),
        ("‘boys’ “. ".repeat(1000), "Elena whispered, “", "” she said."),
        ("9876543210ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".repeat(200), "", ""),
    ];
    for (text, before, after) in targeted {
        for cast in [false, true] {
            for use_r in [false, true] {
                cases.push(CaseInput {
                    text: text.clone(),
                    before: before.to_string(),
                    after: after.to_string(),
                    cast,
                    readings: if use_r { readings.clone() } else { HashMap::new() },
                });
            }
        }
    }

    // 2. 400 truly arbitrary Unicode scalar stress strings (like proptest ".{0,90}" + long lines)
    //    spanning ASCII, Latin-1/Extended, Greek, Cyrillic, Arabic, Devanagari, CJK, combining marks,
    //    punctuation/quotes, Emoji/ZWJ/RIS, Hangul Jamo, control/format chars, and high Unicode planes.
    let unicode_ranges: &[(u32, u32)] = &[
        (0x0000, 0x007F), // ASCII + C0 controls
        (0x0080, 0x024F), // C1 controls + Latin-1 + Latin Extended-A/B
        (0x0300, 0x03FF), // Combining diacritics + Greek
        (0x0400, 0x04FF), // Cyrillic
        (0x0600, 0x06FF), // Arabic (incl. Prepend chars)
        (0x0900, 0x097F), // Devanagari (incl. InCB conjuncts)
        (0x1100, 0x11FF), // Hangul Jamo
        (0x2000, 0x206F), // General Punctuation + format chars + quotes + dashes
        (0x2100, 0x218F), // Letterlike + Number Forms (Kelvin K, Roman numerals)
        (0x2500, 0x27BF), // Box drawing + dingbats + ornaments
        (0x3000, 0x303F), // CJK punctuation
        (0xFF00, 0xFFFF), // Fullwidth + U+FFFC
        (0x1F1E6, 0x1F1FF), // Regional indicators
        (0x1F300, 0x1F9FF), // Emoji
    ];
    for idx in 0..400 {
        let len = if idx % 25 == 0 { 400 } else { 40 + rng.range(120) };
        let mut s = String::new();
        for _ in 0..len {
            let (lo, hi) = unicode_ranges[rng.range(unicode_ranges.len())];
            let cp = lo + (rng.range((hi - lo + 1) as usize) as u32);
            if let Some(c) = char::from_u32(cp) {
                s.push(c);
            }
        }
        cases.push(CaseInput {
            text: s,
            before: String::new(),
            after: String::new(),
            cast: rng.coin(),
            readings: if rng.coin() { readings.clone() } else { HashMap::new() },
        });
    }

    // 3. 1,200 random hostile structured strings mixing quotes, names, verbs, emoji, combining marks,
    //    control chars, punctuation, numbers, no-space blobs, and very long lines.
    let atoms = [
        "Elena", "Marcus", "Dr.", "Mr.", "Mrs.", "J.", "R.", "Bell", "Bennet", "Caoimhe", "Aoife",
        "Renée", "İstanbul", "ΣΟΣ", "Ann", "Lee", "New", "York", "Times", "House", "Park",
        "said", "whispered", "shouted", "asked", "replied", "gasped", "murmured", "cried", "told",
        "paused", "sighed", "laughed", "shook", "her", "his", "head", "she", "he", "they", "and",
        "not", "never", "softly", "loudly", "urgently", "in a whisper", "quiet", "suddenly", "crashed",
        "“", "”", "‘", "’", "\"", "'", "«", "»", "—", "–", "-", "...", "…", ".", ",", ";", ":", "!", "?",
        "(", ")", "[", "]", "1", "2", "1972", "2024-02-29", "6:15", "a.m.", "4:00pm", "$9.25", "$1.5",
        "million", "£1.01", "€0.25", "−5.2%", "XIV", "Chapter", "A.I.", "U.S.", "A.P.I.", "C++", "SQL",
        "https://example.org/x.", "[1, 3–5]", "•", "\t", "\n", "\r\n", "\n\n", "\n* * *\n", "\u{2028}",
        "\u{2029}", "\u{fffc}", "\u{ad}", "\u{200b}", "\u{2063}", "\u{feff}", "\u{0007}", "\u{0080}",
        "🌊", "👨‍👩‍👧‍👦", "🇺🇸", "🇬🇧", "a\u{0301}", "e\u{0301}\u{0308}", "हिन्दी", "s’", "’s", "'s",
        "STOP", "FBI", " ", "  ", "",
    ];
    for idx in 0..1200 {
        let len = if idx % 20 == 0 {
            // Very long line / no-space burst
            250 + rng.range(300)
        } else {
            10 + rng.range(80)
        };
        let no_spaces = idx % 15 == 0;
        let mut text = String::new();
        for _ in 0..len {
            let a = atoms[rng.range(atoms.len())];
            if no_spaces && a.trim().is_empty() {
                continue;
            }
            text.push_str(a);
            if !no_spaces && rng.range(3) != 0 {
                text.push(' ');
            }
        }
        let mut before = String::new();
        for _ in 0..rng.range(12) {
            before.push_str(atoms[rng.range(atoms.len())]);
            if rng.coin() { before.push(' '); }
        }
        let mut after = String::new();
        for _ in 0..rng.range(12) {
            after.push_str(atoms[rng.range(atoms.len())]);
            if rng.coin() { after.push(' '); }
        }
        cases.push(CaseInput {
            text,
            before,
            after,
            cast: rng.coin(),
            readings: if rng.coin() { readings.clone() } else { HashMap::new() },
        });
    }

    cases
}

/// Every word with where it is printed and how it is said, however the takes are cut. A word too long
/// for one take comes in pieces, which are put back together.
fn words(phrases: &[RustPhrase]) -> Vec<(u32, u32, String, bool)> {
    let mut out: Vec<(u32, u32, String, bool)> = Vec::new();
    for p in phrases {
        let spoken = p.spoken.encode_utf16().collect::<Vec<_>>();
        for s in &p.spans {
            let said = String::from_utf16_lossy(&spoken[s.spoken_start as usize..s.spoken_end as usize]);
            match out.last_mut() {
                Some(last) if last.1 == s.start => {
                    last.1 = s.end;
                    last.2.push_str(&said);
                    last.3 &= s.verbatim;
                }
                _ => out.push((s.start, s.end, said, s.verbatim)),
            }
        }
    }
    out
}

/// Words as they are heard, without the marks around them.
fn heard(words: &[(u32, u32, String, bool)]) -> Vec<(u32, String)> {
    let mut out = Vec::new();
    for (start, _, said, verbatim) in words {
        let core = core(said);
        let one_long_character = core.chars().count() == 1 && said.encode_utf16().count() > OLD_LIMIT;
        if core.is_empty() || one_long_character { continue; }
        let lead = if *verbatim { said[..said.find(core).unwrap()].encode_utf16().count() as u32 } else { 0 };
        out.push((start + lead, core.to_string()));
    }
    out
}

/// Where each take's first word is.
fn starts(phrases: &[RustPhrase]) -> Vec<u32> {
    phrases
        .iter()
        .map(|p| {
            let spoken = p.spoken.encode_utf16().collect::<Vec<_>>();
            p.spans
                .iter()
                .find(|s| !core(&String::from_utf16_lossy(&spoken[s.spoken_start as usize..s.spoken_end as usize])).is_empty())
                .map_or(0, |s| s.start)
        })
        .collect()
}

/// Takes grouped so that both sides start and end each group in the same place.
fn groups(r: &[RustPhrase], b: &[RustPhrase]) -> Vec<(std::ops::Range<usize>, std::ops::Range<usize>)> {
    let (rs, bs) = (starts(r), starts(b));
    let (mut i, mut j) = (0, 0);
    let mut out = Vec::new();
    while i < r.len() && j < b.len() {
        let (mut k, mut l) = (i + 1, j + 1);
        while k < r.len() || l < b.len() {
            match (rs.get(k), bs.get(l)) {
                (Some(x), Some(y)) if x == y => break,
                (Some(x), Some(y)) if x < y => k += 1,
                (Some(_), None) => k += 1,
                _ => l += 1,
            }
        }
        out.push((i..k, j..l));
        (i, j) = (k, l);
    }
    out
}

fn joined(phrases: &[RustPhrase]) -> String {
    phrases.iter().map(|p| p.spoken.as_str()).collect::<Vec<_>>().join(" ")
}

/// Words joined by a dash count a space that isn't there.
fn dashes(text: &str) -> usize {
    text.chars().filter(|c| matches!(c, '—' | '–')).count()
}

/// Is a word too long for one of Rust's takes on either side of the end of take `k`? It always
/// stands alone there, in pieces that touch.
fn long_word(r: &[RustPhrase], k: usize) -> bool {
    (k.max(1)..=(k + 2).min(r.len() - 1)).any(|i| {
        !r[i - 1].spoken.ends_with('—')
            && r[i - 1].spans.last().is_some_and(|end| r[i].spans.first().is_some_and(|s| s.start == end.end))
    })
}

/// Without a cast, takes differ only where a sentence was too long for Rust, or is for Blood. With
/// one, both cut at the same changes of speaker.
fn same_boundaries(r: &[RustPhrase], b: &[RustPhrase], plain: Option<(&[RustPhrase], &[RustPhrase])>) -> Result<(), String> {
    if let Some((rp, bp)) = plain {
        let (r, b, rp, bp) = (starts(r), starts(b), starts(rp), starts(bp));
        for at in &r {
            if !rp.contains(at) && !b.contains(at) { return Err(format!("Blood misses the change of speaker at {at}")); }
        }
        for at in &b {
            if !bp.contains(at) && !r.contains(at) { return Err(format!("Blood adds a change of speaker at {at}")); }
        }
        return Ok(());
    }
    for (i, j) in groups(r, b) {
        for k in i.start..i.end - 1 {
            let rest = joined(&r[k..i.end]);
            if cost(&rest, 5, 2) + dashes(&rest) <= OLD_LIMIT && !long_word(r, k) { return Err(format!("Blood joins what Rust ends: {rest:?} after {:?}", joined(&r[i.start..k]))); }
        }
        if j.len() > 1 {
            let whole = joined(&b[j]);
            if cost(&whole, 7, 3) + dashes(&whole) <= NEW_LIMIT { return Err(format!("Blood splits {whole:?}")); }
        }
    }
    Ok(())
}

fn from_json(p: BloodPhraseJson) -> RustPhrase {
    RustPhrase {
        spoken: p.spoken,
        spans: p.spans.into_iter().map(|(start, end, spoken_start, spoken_end, verbatim)| RustSpan { start, end, spoken_start, spoken_end, verbatim }).collect(),
        speaker: p.speaker,
        pace_bits: p.pace_bits,
        gain_bits: p.gain_bits,
        pause_ms: p.pause_ms,
    }
}

fn blood(bin: &Path, tmp: &Path, name: &str, cases: &[CaseInput]) -> (u64, Vec<Vec<RustPhrase>>) {
    let in_path = tmp.join(format!("{name}_in.json"));
    let out_path = tmp.join(format!("{name}_out.json"));
    fs::write(&in_path, serde_json::to_vec(cases).expect("serialize")).expect("write in");
    let status = Command::new(bin)
        .args(["narration", in_path.to_str().unwrap(), out_path.to_str().unwrap()])
        .status()
        .expect("spawn compare_books");
    assert!(status.success(), "Blood compare_books narration failed on {name}");
    let batch: BloodBatchOut = serde_json::from_slice(&fs::read(&out_path).expect("read blood out")).expect("parse blood out");
    assert_eq!(batch.results.len(), cases.len(), "case count mismatch");
    (batch.elapsed_ns, batch.results.into_iter().map(|c| c.into_iter().map(from_json).collect()).collect())
}

fn compare_chunk(bin: &Path, chunk_id: usize, cases: &[CaseInput]) -> MismatchCounts {
    let tmp = tempfile::tempdir().expect("tempdir");
    let t0 = Instant::now();
    let rust_results: Vec<Vec<RustPhrase>> = cases
        .iter()
        .map(|c| rust_narration_reading(&c.text, &c.before, &c.after, c.cast, &c.readings))
        .collect();
    let rust_ns = t0.elapsed().as_nanos();
    let (blood_ns, blood_results) = blood(bin, tmp.path(), &format!("cases{chunk_id}"), cases);
    let plain_cases: Vec<CaseInput> = cases.iter().map(|c| CaseInput { cast: false, ..c.clone() }).collect();
    let (_, blood_plain) = blood(bin, tmp.path(), &format!("plain{chunk_id}"), &plain_cases);

    let mut counts = MismatchCounts { passages: cases.len(), rust_ns, blood_ns: blood_ns as u128, ..Default::default() };
    for (ci, case) in cases.iter().enumerate() {
        let (r, b) = (&rust_results[ci], &blood_results[ci]);
        let place = |what: String| {
            let preview: String = case.text.chars().take(120).collect();
            format!("[chunk {chunk_id} case {ci} cast={} r={}] {what} | text={preview:?}", case.cast, !case.readings.is_empty())
        };
        counts.phrases_rust += r.len();
        counts.phrases_blood += b.len();
        let (rw, bw) = (words(r), words(b));
        counts.ayes += bw.iter().filter(|w| matches!(core(&w.2), "Aye" | "aye") && !w.3).count();
        let plainly = rw == bw;
        if !plainly { counts.marks += 1; }
        if !plainly && heard(&rw) != heard(&bw) {
            counts.words += 1;
            let at = rw.iter().zip(&bw).position(|(x, y)| x != y).unwrap_or(rw.len().min(bw.len()));
            counts.sample(place(format!("word {at} of {}/{}: rust={:?} blood={:?}", rw.len(), bw.len(), rw.get(at), bw.get(at))));
            continue;
        }
        let rust_plain;
        let plain = if case.cast {
            rust_plain = rust_narration_reading(&case.text, &case.before, &case.after, false, &case.readings);
            Some((rust_plain.as_slice(), blood_plain[ci].as_slice()))
        } else {
            None
        };
        if let Err(why) = same_boundaries(r, b, plain) {
            counts.boundaries += 1;
            counts.sample(place(why));
        }
        let all = groups(r, b);
        let one = |k: Option<usize>| k.and_then(|k| all.get(k)).is_none_or(|(i, j)| i.len() == 1 && j.len() == 1);
        for (k, (i, j)) in all.iter().enumerate() {
            let speakers = |some: &[RustPhrase]| { let mut v: Vec<_> = some.iter().map(|p| p.speaker.clone()).collect(); v.dedup(); v };
            if speakers(&r[i.clone()]) != speakers(&b[j.clone()]) {
                counts.speaker += 1;
                counts.sample(place(format!("speaker rust={:?} blood={:?}", speakers(&r[i.clone()]), speakers(&b[j.clone()]))));
            }
            if !one(Some(k)) {
                counts.joined += 1;
                continue;
            }
            let (rp, bp) = (&r[i.start], &b[j.start]);
            counts.same += 1;
            if one(k.checked_sub(1)) && one(Some(k + 1)) {
                counts.alike += 1;
                *counts.pauses.entry((rp.pause_ms, bp.pause_ms)).or_default() += 1;
                let reply = b.get(j.end).is_some_and(|p| p.spoken.starts_with(['“', '‘', '«', '"', '\'']));
                let telling = |old: &[u32], new: &[u32]| (old, new) == TELLING_AFTER_QUOTE;
                if !PAUSES.iter().any(|(old, new, _)| {
                    old.contains(&rp.pause_ms) && new.contains(&bp.pause_ms) && !(reply && telling(old, new))
                }) {
                    counts.pause += 1;
                    counts.sample(place(format!("pause rust={} blood={} after {:?}", rp.pause_ms, bp.pause_ms, bp.spoken)));
                }
                if rp.pace_bits != bp.pace_bits {
                    counts.pace += 1;
                    counts.sample(place(format!("pace rust={} blood={} of {:?}", f32::from_bits(rp.pace_bits), f32::from_bits(bp.pace_bits), bp.spoken)));
                }
                if rp.gain_bits != bp.gain_bits {
                    counts.gain += 1;
                    counts.sample(place(format!("gain rust={} blood={} of {:?}", f32::from_bits(rp.gain_bits), f32::from_bits(bp.gain_bits), bp.spoken)));
                }
            }
        }
    }
    counts
}

fn run_parallel(bin: &Path, cases: &[CaseInput], parts: usize) -> MismatchCounts {
    let parts = parts.clamp(1, 4).min(cases.len().max(1));
    let chunk_size = cases.len().div_ceil(parts);
    let mut totals = MismatchCounts::default();
    std::thread::scope(|s| {
        let handles: Vec<_> = cases
            .chunks(chunk_size)
            .enumerate()
            .map(|(cid, slice)| s.spawn(move || compare_chunk(bin, cid, slice)))
            .collect();
        for h in handles {
            totals.merge(h.join().expect("worker panic"));
        }
    });
    totals
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let bin = PathBuf::from(
        args.get(1)
            .expect("usage: compare-narration <blood-compare-books-bin> <public-domain.txt>"),
    );
    let corpus_path = PathBuf::from(args.get(2).expect("public-domain.txt path"));
    let corpus = fs::read_to_string(&corpus_path).expect("read public-domain.txt");
    let readings = default_readings();

    let raw_passages = cut_public_domain_passages(&corpus);
    let mut pd_cases = Vec::with_capacity(raw_passages.len() * 4);
    for (text, before, after) in &raw_passages {
        for cast in [false, true] {
            for use_r in [false, true] {
                pd_cases.push(CaseInput {
                    text: text.clone(),
                    before: before.clone(),
                    after: after.clone(),
                    cast,
                    readings: if use_r { readings.clone() } else { HashMap::new() },
                });
            }
        }
    }

    let mut rng = Rng(seed(0x0657_A0D1_0B00_CAFE));
    let hostile_cases = generate_hostile_cases(&mut rng, &readings);

    let wall0 = Instant::now();
    let pd_counts = run_parallel(&bin, &pd_cases, 4);
    let hostile_counts = run_parallel(&bin, &hostile_cases, 4);
    let wall_s = wall0.elapsed().as_secs_f64();

    // Sequential 1-thread speed benchmark on public-domain passages (cast=true, with readings)
    let bench_cases: Vec<CaseInput> = raw_passages
        .iter()
        .map(|(text, before, after)| CaseInput {
            text: text.clone(),
            before: before.clone(),
            after: after.clone(),
            cast: true,
            readings: readings.clone(),
        })
        .collect();
    let bench_counts = compare_chunk(&bin, 99, &bench_cases);

    println!("Deliberate differences:");
    println!("  1. \"Ay\" is read \"Aye\"");
    println!("  2. a take holds {NEW_LIMIT}, not {OLD_LIMIT}: fewer sentences are split, and others at a better place");
    println!("  3. pauses, in ms:");
    for (old, new, what) in PAUSES {
        println!("       {old:?} -> {new:?}  {what}");
    }
    println!("  4. pace, gain and pause are compared only where a take and both its neighbours are the same takes");
    for (name, c) in [("Public-domain text", &pd_counts), ("Hostile and random text", &hostile_counts)] {
        println!("=== {name} ({} runs) ===", c.passages);
        println!("  takes: rust={} blood={} | the same take: {} (with the same neighbours, so pace, gain and pause compared: {}) | sentences cut differently: {} | \"Aye\": {} | passages where only marks differ: {}",
            c.phrases_rust, c.phrases_blood, c.same, c.alike, c.joined, c.ayes, c.marks);
        let pauses: Vec<String> = c.pauses.iter().map(|((r, b), n)| format!("{r}->{b} x{n}")).collect();
        println!("  pauses: {}", pauses.join(", "));
        println!("  unexpected: words={} boundaries={} speaker={} pace={} gain={} pause={}", c.words, c.boundaries, c.speaker, c.pace, c.gain, c.pause);
        for s in &c.samples {
            println!("  DIFF: {s}");
        }
    }

    let rust_us = (bench_counts.rust_ns as f64) / 1000.0 / (bench_counts.passages as f64);
    let blood_us = (bench_counts.blood_ns as f64) / 1000.0 / (bench_counts.passages as f64);
    println!(
        "=== Speed Benchmark (1-thread, {} passages, cast=true + pronunciations) ===",
        bench_counts.passages
    );
    println!(
        "  Rust:  {:.1} us/passage ({:.2} ms total)\n  Blood: {:.1} us/passage ({:.2} ms total) | ratio Blood/Rust = {:.2}x",
        rust_us,
        (bench_counts.rust_ns as f64) / 1e6,
        blood_us,
        (bench_counts.blood_ns as f64) / 1e6,
        blood_us / rust_us.max(1e-9)
    );
    println!("Wall time (4-way parallel diff): {:.2}s", wall_s);

    let total = pd_counts.total_mismatches() + hostile_counts.total_mismatches() + bench_counts.total_mismatches();
    println!("TOTAL UNEXPECTED DIFFERENCES: {total}");
    if total > 0 {
        std::process::exit(1);
    }
}
