//! Changing a mono stream's sample rate, a block at a time.
//!
//! A microphone is read at whatever rate its device runs at: Apple's output
//! unit converts the rate of what it plays, but not of what it records. So
//! what is read is resampled here to the rate the processing works in. A
//! windowed sinc, cut off below the lower of the two Nyquist frequencies so
//! nothing above it folds back, read from a table of 512 fractional
//! positions with the neighbours blended. A block's result does not depend on
//! how the stream was cut into blocks.

use std::sync::OnceLock;

/// Taps each side of the point being made: 16 input samples, a third of a
/// millisecond at 48 kHz, which is all the delay this adds.
const HALF: usize = 16;
const TAPS: usize = HALF * 2;
/// Fractional positions in the table, between which the taps are blended.
const PHASES: usize = 512;
/// How far below the lower Nyquist the cut-off sits, leaving the window room
/// to roll off before it.
const BANDWIDTH: f64 = 0.92;

pub(crate) struct Resampler {
    /// The rates, which make every position an exact fraction: positions are
    /// counted in `1 / to` of an input sample, so rounding never drifts and
    /// cutting the stream elsewhere changes nothing.
    from: u64,
    to: u64,
    /// Where the next output sample falls, from `held[0]`, in `1 / to` of an
    /// input sample.
    at: u64,
    /// Input still needed: the taps behind the next point, and what has not
    /// been reached yet. Starts with `HALF - 1` samples of silence, so the
    /// first point has taps behind it.
    held: Vec<f32>,
    table: Option<&'static [[f32; TAPS]]>,
}

impl Resampler {
    pub(crate) fn new(from: u32, to: u32) -> Resampler {
        // A rate of nothing has no ratio to work to: passed through, rather
        // than a position that never moves.
        let table = (from != to && from != 0 && to != 0)
            .then(|| table_for(from.min(to) as f64 / from as f64));
        let to = u64::from(to.max(1));
        Resampler {
            from: u64::from(from),
            to,
            at: (HALF as u64 - 1) * to,
            held: vec![0.0; HALF - 1],
            table,
        }
    }

    /// `input` at the new rate, added to `out`: as many samples as the input
    /// so far reaches, the rest coming with the next block.
    pub(crate) fn process(&mut self, input: &[i16], out: &mut Vec<i16>) {
        let Some(table) = self.table else {
            out.extend_from_slice(input);
            return;
        };
        self.held.extend(input.iter().map(|&s| f32::from(s)));
        loop {
            let whole = (self.at / self.to) as usize;
            let first = whole + 1 - HALF;
            if first + TAPS > self.held.len() {
                break;
            }
            let place = (self.at % self.to) as f64 / self.to as f64 * PHASES as f64;
            let row = place.floor() as usize;
            let blend = (place - row as f64) as f32;
            let (low, high) = (&table[row], &table[row + 1]);
            let samples = &self.held[first..first + TAPS];
            let mut sum = 0.0_f32;
            for tap in 0..TAPS {
                let weight = low[tap] + (high[tap] - low[tap]) * blend;
                sum += samples[tap] * weight;
            }
            out.push(sum.round().clamp(f32::from(i16::MIN), f32::from(i16::MAX)) as i16);
            self.at += self.from;
        }
        // Drop what no later point reaches back to.
        let keep_from = ((self.at / self.to) as usize + 1).saturating_sub(HALF);
        let keep_from = keep_from.min(self.held.len());
        if keep_from > 0 {
            self.held.drain(..keep_from);
            self.at -= keep_from as u64 * self.to;
        }
    }
}

/// The taps for a cut-off at `fraction` of the input's Nyquist, at each of
/// [`PHASES`] + 1 fractional positions, each row summing to one so a steady
/// level passes unchanged. Made once per ratio: few rates ever meet.
fn table_for(fraction: f64) -> &'static [[f32; TAPS]] {
    static TABLES: OnceLock<std::sync::Mutex<Vec<(u64, &'static [[f32; TAPS]])>>> = OnceLock::new();
    let key = fraction.to_bits();
    let tables = TABLES.get_or_init(Default::default);
    let mut tables = tables.lock().unwrap_or_else(|e| e.into_inner());
    if let Some((_, table)) = tables.iter().find(|(k, _)| *k == key) {
        return table;
    }
    let cutoff = 0.5 * fraction * BANDWIDTH;
    let rows: Vec<[f32; TAPS]> = (0..=PHASES)
        .map(|phase| {
            let offset = phase as f64 / PHASES as f64;
            let mut row = [0.0_f64; TAPS];
            for (tap, weight) in row.iter_mut().enumerate() {
                // The tap's distance from the point, in input samples.
                let x = tap as f64 - (HALF - 1) as f64 - offset;
                *weight = 2.0 * cutoff * sinc(2.0 * cutoff * x) * window(x);
            }
            let total: f64 = row.iter().sum();
            row.map(|weight| (weight / total) as f32)
        })
        .collect();
    let table: &'static [[f32; TAPS]] = Box::leak(rows.into_boxed_slice());
    tables.push((key, table));
    table
}

fn sinc(x: f64) -> f64 {
    if x.abs() < 1e-9 {
        1.0
    } else {
        (std::f64::consts::PI * x).sin() / (std::f64::consts::PI * x)
    }
}

/// Blackman, over the taps' reach.
fn window(x: f64) -> f64 {
    let r = x / HALF as f64;
    if r.abs() >= 1.0 {
        return 0.0;
    }
    let a = std::f64::consts::PI * r;
    0.42 + 0.5 * a.cos() + 0.08 * (2.0 * a).cos()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tone(rate: u32, hz: f64, seconds: f64, amplitude: f64) -> Vec<i16> {
        let count = (f64::from(rate) * seconds) as usize;
        (0..count)
            .map(|n| {
                let t = n as f64 / f64::from(rate);
                (amplitude * (std::f64::consts::TAU * hz * t).sin()) as i16
            })
            .collect()
    }

    fn rms(samples: &[i16]) -> f64 {
        let sum: f64 = samples.iter().map(|&s| f64::from(s).powi(2)).sum();
        (sum / samples.len().max(1) as f64).sqrt()
    }

    /// The tone's strength at `hz`, as an amplitude (Goertzel).
    fn strength(samples: &[i16], rate: u32, hz: f64) -> f64 {
        let w = std::f64::consts::TAU * hz / f64::from(rate);
        let (mut s1, mut s2) = (0.0, 0.0);
        for &x in samples {
            let s = f64::from(x) + 2.0 * w.cos() * s1 - s2;
            s2 = s1;
            s1 = s;
        }
        let power = s1 * s1 + s2 * s2 - 2.0 * w.cos() * s1 * s2;
        2.0 * power.sqrt() / samples.len() as f64
    }

    fn whole(from: u32, to: u32, input: &[i16]) -> Vec<i16> {
        let mut out = Vec::new();
        Resampler::new(from, to).process(input, &mut out);
        out
    }

    #[test]
    fn the_same_rate_passes_through() {
        let input = tone(48_000, 440.0, 0.1, 8000.0);
        assert_eq!(whole(48_000, 48_000, &input), input);
    }

    #[test]
    fn a_rate_of_nothing_passes_through() {
        for (from, to) in [(0, 48_000), (48_000, 0)] {
            let mut out = Vec::new();
            Resampler::new(from, to).process(&[1, 2, 3], &mut out);
            assert_eq!(out, [1, 2, 3]);
        }
    }

    #[test]
    fn a_second_in_is_a_second_out() {
        for (from, to) in [(44_100, 48_000), (96_000, 48_000), (16_000, 48_000)] {
            let out = whole(from, to, &vec![0; from as usize]);
            let expected = to as usize;
            assert!(
                out.len().abs_diff(expected) <= HALF * 4,
                "{from} to {to}: {} samples",
                out.len()
            );
        }
    }

    #[test]
    fn blocks_make_no_difference() {
        let input = tone(44_100, 997.0, 0.5, 12_000.0);
        let all_at_once = whole(44_100, 48_000, &input);
        let mut resampler = Resampler::new(44_100, 48_000);
        let mut in_blocks = Vec::new();
        let mut rest = &input[..];
        for size in [1, 441, 7, 512, 1000, 3].iter().cycle() {
            if rest.is_empty() {
                break;
            }
            let (block, after) = rest.split_at((*size).min(rest.len()));
            resampler.process(block, &mut in_blocks);
            rest = after;
        }
        assert_eq!(in_blocks, all_at_once);
    }

    #[test]
    fn a_tone_keeps_its_pitch_and_level() {
        let input = tone(44_100, 1000.0, 1.0, 10_000.0);
        let out = whole(44_100, 48_000, &input);
        // Past the start, where the taps reach back into silence.
        let steady = &out[1000..47_000];
        let at_tone = strength(steady, 48_000, 1000.0);
        assert!((at_tone / 10_000.0 - 1.0).abs() < 0.02, "{at_tone}");
        assert!(strength(steady, 48_000, 1100.0) < 200.0);
        assert!((rms(steady) / (10_000.0 / 2f64.sqrt()) - 1.0).abs() < 0.02);
    }

    #[test]
    fn what_the_new_rate_cannot_hold_is_taken_out() {
        // 30 kHz at 96 kHz has no place at 48 kHz, where it would fold back
        // to 18 kHz.
        let input = tone(96_000, 30_000.0, 0.5, 10_000.0);
        let out = whole(96_000, 48_000, &input);
        let steady = &out[500..23_500];
        assert!(rms(steady) < 10_000.0 * 0.01, "{}", rms(steady));
        // While speech passes.
        let voice = whole(96_000, 48_000, &tone(96_000, 3000.0, 0.5, 10_000.0));
        assert!((strength(&voice[500..23_500], 48_000, 3000.0) / 10_000.0 - 1.0).abs() < 0.02);
    }

    #[test]
    fn a_steady_level_stays_put() {
        let out = whole(44_100, 48_000, &vec![5000; 44_100]);
        assert!(out[100..47_000].iter().all(|&s| (s - 5000).abs() <= 1));
    }
}
