//! Pure text processing on a bounded excerpt from the reader.

use inkling_books::narration;
use std::collections::HashMap;

#[derive(uniffi::Record)]
pub struct NarrationPhrase {
    pub spoken: String,
    pub spans: Vec<NarrationSpan>,
    pub speaker: Option<String>,
    pub pace: f32,
    pub gain_db: f32,
    pub pause_ms: u32,
}

/// Half-open UTF-16 ranges, relative to the input and the utterance respectively.
#[derive(uniffi::Record)]
pub struct NarrationSpan {
    pub start: u32,
    pub end: u32,
    pub spoken_start: u32,
    pub spoken_end: u32,
    /// An equal-length correction can still put word boundaries in different places.
    pub verbatim: bool,
}

#[uniffi::export]
pub fn narration_phrases(text: String) -> Vec<NarrationPhrase> {
    narration_reading(text, String::new(), String::new(), false, HashMap::new())
}

#[uniffi::export]
pub fn narration_reading(
    text: String,
    before: String,
    after: String,
    cast: bool,
    readings: HashMap<String, String>,
) -> Vec<NarrationPhrase> {
    let phrases = narration::with_pronunciations(&text, &readings);
    let original = text.encode_utf16().collect::<Vec<_>>();
    narration::performance::direct(&text, &before, &after, phrases, cast)
        .into_iter()
        .map(|part| {
            let spoken = part.phrase.spoken.encode_utf16().collect::<Vec<_>>();
            let mut spans = Vec::with_capacity(part.phrase.spans.len());
            for span in part.phrase.spans {
                let source = &original[span.source.clone()];
                let uttered = &spoken[span.spoken.clone()];
                let mut mapping = NarrationSpan {
                    start: span.source.start as u32,
                    end: span.source.end as u32,
                    spoken_start: span.spoken.start as u32,
                    spoken_end: span.spoken.end as u32,
                    verbatim: source == uttered,
                };
                // Keep unchanged quotation marks and end punctuation outside
                // a replacement's word highlight. The complete phrase still
                // covers them, and the reported offsets remain in UTF-16.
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
                            spans.push(NarrationSpan {
                                end: mapping.start + lead,
                                spoken_end: mapping.spoken_start + lead,
                                verbatim: true,
                                ..mapping
                            });
                            mapping.start += lead;
                            mapping.spoken_start += lead;
                        }
                        if trail != 0 {
                            spans.push(NarrationSpan {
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
            NarrationPhrase {
                spoken: part.phrase.spoken,
                spans,
                speaker: part.speaker,
                pace: part.pace,
                gain_db: part.gain_db,
                pause_ms: part.pause_ms,
            }
        })
        .collect()
}
