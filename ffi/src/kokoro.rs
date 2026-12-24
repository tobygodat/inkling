//! Kokoro v1.0 with a local US English frontend. Keep one session across utterances.
//! The caller verifies the immutable model and voice pack before passing them here.
use std::io::Cursor;
use std::sync::{Arc, Mutex};

use loqui_g2p::{Dialect, G2p, OovFallback};
use ort::{ep, session::Session, value::Tensor};

use crate::InklingError;

#[derive(uniffi::Object)]
pub struct Kokoro {
    g2p: G2p,
    session: Mutex<Session>,
}

fn unavailable(_: impl std::fmt::Display) -> InklingError {
    // Do not put the spoken passage or a local path in a user-facing error.
    InklingError::InvalidRequest {
        message: "Couldn’t render this passage with the downloaded voice.".into(),
    }
}

#[uniffi::export]
impl Kokoro {
    #[uniffi::constructor]
    pub fn open(path: String) -> Result<Arc<Self>, InklingError> {
        let env = ort::init()
            .with_telemetry(false)
            .build()
            .map_err(unavailable)?;
        // The Apple binary includes Core ML. Keep inference on the CPU for predictable
        // background playback and release large variable-size buffers between sentences.
        let session = Session::builder(&env)
            .map_err(unavailable)?
            .with_auto_device(ort::session::builder::AutoDevicePolicy::PreferCPU)
            .map_err(unavailable)?
            .with_execution_providers([ep::CPU::default().with_arena_allocator(false).build()])
            .map_err(unavailable)?
            .with_intra_threads(3)
            .map_err(unavailable)?
            .with_intra_op_spinning(false)
            .map_err(unavailable)?
            .commit_from_file(path)
            .map_err(unavailable)?;
        let g2p = G2p::new(Dialect::American, OovFallback::Neural).map_err(unavailable)?;
        Ok(Arc::new(Self {
            session: Mutex::new(session),
            g2p,
        }))
    }

    pub fn speak(&self, text: String, voice: Vec<u8>) -> Result<Vec<u8>, InklingError> {
        if text.len() > 4096 {
            return Err(unavailable("unbounded input"));
        }
        let phones = self.g2p.phonemize(&text);
        let ids = encode(&phones);
        let style = style_row(&voice, ids.len().saturating_sub(2))?;
        let input = Tensor::from_array(([1, ids.len()], ids)).map_err(unavailable)?;
        let style = Tensor::from_array(([1, 256], style)).map_err(unavailable)?;
        let speed = Tensor::from_array(([1], vec![0.96_f32])).map_err(unavailable)?;
        let mut session = self.session.lock().map_err(unavailable)?;
        let outputs = session
            .run(ort::inputs![input, style, speed])
            .map_err(unavailable)?;
        let (_, samples) = outputs[0]
            .try_extract_tensor::<f32>()
            .map_err(unavailable)?;
        wav(samples)
    }
}

// Index in the ONNX export's tokenizer.json. Underscores mark unused IDs.
// Leave a boundary token on each side and never truncate the end of a sentence.
const VOCAB: &str = r#"$;:,.!?__—…"()“” ̃ʣʥʦʨᵝꭧAI_____O_Q_ST__W_Yᵊabcdef_hijklmnopqrstuvwxyzɑɐɒæ__βɔɕç_ɖðʤə_ɚɛɜ__ɟ_ɡ______ɥ_ɨɪʝ______ɯɰŋɳɲɴø_ɸθœ__ɹ_ɾɻ_ʁɽʂʃʈʧ_ʊʋ_ʌɣɤ_χʎ___ʒʔ_______ˈˌː___ʰ_ʲ____↓_→↗↘___ᵻ"#;
fn encode(phones: &str) -> Vec<i64> {
    let mut ids = vec![0];
    for c in phones.chars().filter(|c| !matches!(c, '_' | '$')) {
        if let Some(id) = VOCAB.chars().position(|v| v == c) {
            ids.push(id as i64);
        }
    }
    ids.push(0);
    ids
}

fn style_row(voice: &[u8], length: usize) -> Result<Vec<f32>, InklingError> {
    // Each voice contains one 256-float embedding for each unpadded input length.
    if !(1..=510).contains(&length) || voice.len() != 510 * 1024 {
        return Err(unavailable("invalid style dimensions"));
    }
    Ok(voice[(length - 1) * 1024..length * 1024]
        .as_chunks::<4>()
        .0
        .iter()
        .map(|&bytes| f32::from_le_bytes(bytes))
        .collect())
}

fn wav(samples: &[f32]) -> Result<Vec<u8>, InklingError> {
    let voiced = |v: &f32| v.abs() > 0.005;
    let first = samples
        .iter()
        .position(voiced)
        .ok_or_else(|| unavailable("silent"))?;
    let last = samples.iter().rposition(voiced).unwrap_or(first);
    // Keep consonant attacks and natural releases, trimming only excess model padding.
    let clip = &samples[first.saturating_sub(1440)..(last + 3360).min(samples.len())];
    let mut bytes = Cursor::new(Vec::with_capacity(44 + clip.len() * 2));
    let format = hound::WavSpec {
        channels: 1,
        sample_rate: 24000,
        bits_per_sample: 16,
        sample_format: hound::SampleFormat::Int,
    };
    let mut writer = hound::WavWriter::new(&mut bytes, format).map_err(unavailable)?;
    for &sample in clip {
        writer
            .write_sample((sample * 32767.0) as i16)
            .map_err(unavailable)?;
    }
    writer.finalize().map_err(unavailable)?;
    Ok(bytes.into_inner())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tokenizer_keeps_stress_and_selects_the_unpadded_voice_row() {
        assert_eq!(encode("həlˈO!"), [0, 50, 83, 54, 156, 31, 5, 0]);
        let mut voice = vec![0; 510 * 1024];
        voice[5 * 1024..5 * 1024 + 4].copy_from_slice(&0.25f32.to_le_bytes());
        assert_eq!(style_row(&voice, 6).unwrap()[0], 0.25);
        assert!(style_row(&voice, 511).is_err());
        assert!(style_row(&voice, 0).is_err());
        assert!(style_row(&voice[..100], 1).is_err());
    }
}
