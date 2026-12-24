//! Pure text processing on a bounded excerpt from the reader.

use inkling_books::narration;

#[derive(uniffi::Record)]
pub struct NarrationPhrase {
    pub spoken: String,
    pub spans: Vec<NarrationSpan>,
}

/// Half-open UTF-16 ranges, relative to the input and the utterance respectively.
#[derive(uniffi::Record)]
pub struct NarrationSpan {
    pub start: u32,
    pub end: u32,
    pub spoken_start: u32,
    pub spoken_end: u32,
}

#[uniffi::export]
pub fn narration_phrases(text: String) -> Vec<NarrationPhrase> {
    narration::phrases(&text)
        .into_iter()
        .map(|phrase| NarrationPhrase {
            spoken: phrase.spoken,
            spans: phrase
                .spans
                .into_iter()
                .map(|span| NarrationSpan {
                    start: span.source.start as u32,
                    end: span.source.end as u32,
                    spoken_start: span.spoken.start as u32,
                    spoken_end: span.spoken.end as u32,
                })
                .collect(),
        })
        .collect()
}
