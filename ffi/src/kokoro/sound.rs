//! Finish a single take at the model's native 24 kHz. Segment-local measurements
//! make seeking, pre-rendering and a cold start sound the same.
use std::{f32::consts::PI, io::Cursor};

use super::{Delivery, InklingError, unavailable};

const MS: usize = 24;
const HEAD: usize = 30 * MS;
const TAIL: usize = 60 * MS;

fn amplitude(db: f32) -> f32 {
    10.0_f32.powf(db / 20.0)
}

/// First-order shelf with a trapezoidal integrator. Complementary low and high
/// bands sum back to the unmodified sample at neutral gain.
fn shelf(samples: &mut [f32], hz: f32, db: f32, bass: bool) {
    if db == 0.0 {
        return;
    }
    let g = (PI * hz / 24000.0).tan();
    let coefficient = g / (1.0 + g);
    let amount = amplitude(db) - 1.0;
    let mut state = 0.0;
    for x in samples {
        let change = (*x - state) * coefficient;
        let low = state + change;
        state = low + change;
        *x += amount * if bass { low } else { *x - low };
    }
}

fn energy(block: &[f32]) -> f32 {
    block.iter().map(|x| x * x).sum::<f32>() / block.len() as f32
}

/// Ignore pauses when estimating level. Correct only part of the difference
/// between takes, never the dynamics within a line or a directed quiet moment.
fn level(samples: &[f32]) -> Result<f32, InklingError> {
    let mut sum = 0.0;
    let mut count = 0;
    for power in samples.chunks(10 * MS).map(energy).filter(|&r| r > 0.0001) {
        sum += power;
        count += 1;
    }
    if count == 0 {
        return Err(unavailable("silent"));
    }
    let rms = (sum / count as f32).sqrt();
    Ok((0.094 / rms).powf(0.7).clamp(0.67, 1.5))
}

fn finish(x: f32) -> i16 {
    // Unity through the body of the signal, a smooth knee on unusually hot
    // peaks, and a little over 1 dB of headroom before PCM quantization.
    let value = if x.abs() > 0.65 {
        x.signum() * (0.65 + 0.23 * ((x.abs() - 0.65) / 0.23).tanh())
    } else {
        x
    };
    (value * 32767.0).round() as i16
}

pub(super) fn wav(samples: &[f32], delivery: Delivery) -> Result<Vec<u8>, InklingError> {
    if ![delivery.gain_db, delivery.warmth, delivery.brightness]
        .into_iter()
        .all(f32::is_finite)
        || samples.iter().any(|s| !s.is_finite())
    {
        return Err(unavailable("invalid audio"));
    }
    // A low-energy fricative can start well before the first vowel peak. Keep
    // the whole active block plus a safety margin, on both sides of the take.
    const BLOCK: usize = 4 * MS;
    let active = |block: &[f32]| energy(block) >= 0.001_f32.powi(2);
    let first = samples
        .chunks(BLOCK)
        .position(active)
        .ok_or_else(|| unavailable("silent"))?
        * BLOCK;
    let end = samples.len() - samples.rchunks(BLOCK).position(active).unwrap_or(0) * BLOCK;
    let mut clip = samples[first.saturating_sub(HEAD)..(end + TAIL).min(samples.len())].to_vec();
    // A quiet delivery loses a little presence, as when a reader lowers
    // their voice. Use the directed level, never the recording's loudness.
    // The narrator and the listener's chosen blend stay the same.
    let quiet = (-delivery.gain_db - 1.0).clamp(0.0, 1.0);
    shelf(
        &mut clip,
        275.0,
        4.5 * delivery.warmth.clamp(-1.0, 1.0) + quiet * 0.8,
        true,
    );
    shelf(
        &mut clip,
        3400.0,
        4.0 * delivery.brightness.clamp(-1.0, 1.0) - quiet * 0.6,
        false,
    );
    let gain = level(&clip)? * amplitude(delivery.gain_db.clamp(-3.0, 3.0));

    // Put the pause in the buffer itself. It scales with playback speed and
    // survives a lock, a pause, or a chapter read back from disk.
    let padding = (delivery.pause_ms.min(2000) as usize * MS).saturating_sub(HEAD + TAIL);
    let mut bytes = Cursor::new(Vec::with_capacity(44 + (clip.len() + padding) * 2));
    let format = hound::WavSpec {
        channels: 1,
        sample_rate: 24000,
        bits_per_sample: 16,
        sample_format: hound::SampleFormat::Int,
    };
    let mut writer = hound::WavWriter::new(&mut bytes, format).map_err(unavailable)?;
    for (i, &sample) in clip.iter().enumerate() {
        let edge = i.min(clip.len() - 1 - i);
        let t = (edge as f32 / (5 * MS) as f32).min(1.0);
        let fade = t * t * (3.0 - 2.0 * t);
        writer
            .write_sample(finish(sample * gain * fade))
            .map_err(unavailable)?;
    }
    for _ in 0..padding {
        writer.write_sample(0_i16).map_err(unavailable)?;
    }
    writer.finalize().map_err(unavailable)?;
    Ok(bytes.into_inner())
}

#[cfg(test)]
mod tests {
    use super::*;

    const PLAIN: Delivery = Delivery {
        pace: 1.0,
        gain_db: 0.0,
        warmth: 0.0,
        brightness: 0.0,
        pause_ms: 0,
    };

    #[test]
    fn a_loud_attack_and_release_join_silence_without_steps_or_clipping() {
        let mut samples = vec![0.12_f32; 4800];
        samples[2400] = 1.3;
        let bytes = wav(&samples, PLAIN).unwrap();
        let data: Vec<_> = hound::WavReader::new(&bytes[..])
            .unwrap()
            .into_samples::<i16>()
            .map(Result::unwrap)
            .collect();
        assert_eq!(data.first(), Some(&0));
        assert_eq!(data.last(), Some(&0));
        assert!(data.iter().all(|v| v.unsigned_abs() < 30_000));
        assert!(data[1000] > 1000);
    }

    #[test]
    fn retains_soft_consonants_and_counts_edge_padding_only_once() {
        let mut take = vec![0.0_f32; 1200 * MS];
        take[400 * MS..800 * MS].fill(0.002);
        take[510 * MS..680 * MS].fill(0.113);
        let bytes = wav(
            &take,
            Delivery {
                pause_ms: 330,
                ..PLAIN
            },
        )
        .unwrap();
        let pcm = hound::WavReader::new(&bytes[..])
            .unwrap()
            .into_samples::<i16>()
            .map(Result::unwrap)
            .collect::<Vec<_>>();
        assert_eq!(pcm.len(), 730 * MS);
        assert!(pcm[35 * MS] > 40 && pcm[420 * MS] > 40);
        assert!(pcm[430 * MS..].iter().all(|&s| s == 0));
        assert!(wav(&[0.0; 2048], PLAIN).is_err());
    }

    #[test]
    fn shelves_change_the_balance_not_just_the_volume() {
        let tone = |hz: f32| {
            (0..24000)
                .map(|n| (hz * 2.0 * PI * n as f32 / 24000.0).sin())
                .collect::<Vec<_>>()
        };
        for (low, center, target, other) in [(true, 275., 125., 5600.), (false, 3400., 5600., 125.)]
        {
            let gain = |hz| {
                let mut input = tone(hz);
                let original = energy(&input);
                shelf(&mut input, center, 4.0, low);
                (energy(&input) / original).sqrt()
            };
            assert!(gain(target) > 1.35);
            assert!(gain(other) < 1.02);
        }

        // Compare two bands within the same take so gain matching cancels.
        // Quiet direction should soften the edge without burying consonants.
        let mut test = tone(125.);
        test.extend(tone(5600.));
        let balance = |delivery| {
            let data = wav(&test, delivery).unwrap();
            let samples: Vec<_> = hound::WavReader::new(&data[..])
                .unwrap()
                .into_samples::<i16>()
                .map(|s| f32::from(s.unwrap()))
                .collect();
            (energy(&samples[300..23700]) / energy(&samples[24300..47700])).sqrt()
        };
        let quiet = Delivery {
            pace: 0.94,
            gain_db: -2.0,
            ..PLAIN
        };
        let ratio = balance(quiet) / balance(PLAIN);
        assert!((1.08..1.24).contains(&ratio));
    }
}
