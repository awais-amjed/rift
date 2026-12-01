//! A block of sound as ScreenCaptureKit hands it, made into what the share's
//! track takes: 48 kHz, two channels interleaved, 16-bit.
//!
//! ScreenCaptureKit is asked for 48 kHz stereo, but it says what it sends
//! with every buffer, and that is what counts: 32-bit float in one buffer
//! per channel is its usual shape, and nothing stops another rate, a single
//! channel or more than two. So each block is read by the shape it states.
//! Pure, so it is tested on any computer; `macos.rs` feeds it.
use super::{NUM_CHANNELS, SAMPLE_RATE};
use crate::coreaudio::Resampler;

/// How one sample is stored.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) enum Sample {
    F32,
    I16,
    I32,
}

impl Sample {
    fn bytes(self) -> usize {
        match self {
            Sample::I16 => 2,
            Sample::F32 | Sample::I32 => 4,
        }
    }

    /// The sample at the start of `bytes`, scaled to 16 bits.
    fn read(self, bytes: &[u8]) -> i16 {
        match self {
            Sample::I16 => i16::from_ne_bytes([bytes[0], bytes[1]]),
            Sample::I32 => {
                (i32::from_ne_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]) >> 16) as i16
            }
            Sample::F32 => {
                let value = f32::from_ne_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]);
                if value.is_nan() {
                    return 0;
                }
                (value * f32::from(i16::MAX))
                    .round()
                    .clamp(f32::from(i16::MIN), f32::from(i16::MAX)) as i16
            }
        }
    }
}

/// The shape a block says it has.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct Layout {
    pub rate: u32,
    pub channels: usize,
    pub sample: Sample,
    /// Every channel in one buffer, frame by frame; otherwise one buffer
    /// per channel.
    pub interleaved: bool,
}

/// Turns a stream's blocks into the share's sound, keeping what the rate
/// change carries from one block to the next.
pub(crate) struct ToShare {
    /// The shape the resamplers were made for: a change starts them again.
    layout: Option<Layout>,
    left: Resampler,
    right: Resampler,
}

impl Default for ToShare {
    fn default() -> Self {
        Self {
            layout: None,
            left: Resampler::new(SAMPLE_RATE, SAMPLE_RATE),
            right: Resampler::new(SAMPLE_RATE, SAMPLE_RATE),
        }
    }
}

impl ToShare {
    /// `frames` frames held in `buffers` as `layout` says, as interleaved
    /// stereo at the share's rate. A block whose buffers do not hold what its
    /// layout says is read as far as they go: a short buffer gives fewer
    /// frames, never a read past its end.
    ///
    /// One channel plays on both sides; of more than two, the first two
    /// (front left and right) are kept, which is how ScreenCaptureKit orders
    /// them.
    pub(crate) fn convert(&mut self, layout: Layout, buffers: &[&[u8]], frames: usize) -> Vec<i16> {
        if layout.channels == 0 || layout.rate == 0 {
            return Vec::new();
        }
        if self.layout != Some(layout) {
            self.layout = Some(layout);
            self.left = Resampler::new(layout.rate, SAMPLE_RATE);
            self.right = Resampler::new(layout.rate, SAMPLE_RATE);
        }
        let size = layout.sample.bytes();
        // Where channel `c` of frame `f` starts: (buffer, byte offset).
        let at = |c: usize, f: usize| {
            if layout.interleaved {
                (0, (f * layout.channels + c) * size)
            } else {
                (c, f * size)
            }
        };
        let readable = |c: usize| {
            let (buffer, _) = at(c, 0);
            let Some(bytes) = buffers.get(buffer) else {
                return 0;
            };
            if layout.interleaved {
                bytes.len() / (size * layout.channels)
            } else {
                bytes.len() / size
            }
        };
        let right_channel = if layout.channels > 1 { 1 } else { 0 };
        let frames = frames.min(readable(0)).min(readable(right_channel));
        let side = |c: usize| -> Vec<i16> {
            (0..frames)
                .map(|f| {
                    let (buffer, offset) = at(c, f);
                    layout.sample.read(&buffers[buffer][offset..offset + size])
                })
                .collect()
        };
        let (left_in, right_in) = (side(0), side(right_channel));
        let (mut left, mut right) = (Vec::with_capacity(frames), Vec::with_capacity(frames));
        self.left.process(&left_in, &mut left);
        self.right.process(&right_in, &mut right);
        // Both sides are fed alike, so they come out alike.
        let frames = left.len().min(right.len());
        let mut out = Vec::with_capacity(frames * NUM_CHANNELS as usize);
        for f in 0..frames {
            out.push(left[f]);
            out.push(right[f]);
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn layout(rate: u32, channels: usize, sample: Sample, interleaved: bool) -> Layout {
        Layout {
            rate,
            channels,
            sample,
            interleaved,
        }
    }

    fn f32_bytes(values: &[f32]) -> Vec<u8> {
        values.iter().flat_map(|v| v.to_ne_bytes()).collect()
    }

    #[test]
    fn planar_float_stereo_at_48k_is_interleaved_as_it_is() {
        let left = f32_bytes(&[0.5, -0.5, 1.0]);
        let right = f32_bytes(&[0.25, 0.0, -1.0]);
        let out = ToShare::default().convert(
            layout(48_000, 2, Sample::F32, false),
            &[&left, &right],
            3,
        );
        assert_eq!(out, [16384, 8192, -16384, 0, 32767, -32767]);
    }

    #[test]
    fn loud_float_is_clipped_not_wrapped() {
        let both = f32_bytes(&[2.0, -2.0, f32::NAN]);
        let out =
            ToShare::default().convert(layout(48_000, 1, Sample::F32, false), &[&both], 3);
        assert_eq!(out, [32767, 32767, -32768, -32768, 0, 0]);
    }

    #[test]
    fn one_channel_plays_on_both_sides() {
        let mono: Vec<u8> = [100i16, -200].iter().flat_map(|v| v.to_ne_bytes()).collect();
        let out = ToShare::default().convert(layout(48_000, 1, Sample::I16, true), &[&mono], 2);
        assert_eq!(out, [100, 100, -200, -200]);
    }

    #[test]
    fn of_more_channels_the_front_two_are_kept() {
        // Four channels interleaved: L, R, then two more that are left out.
        let block: Vec<u8> = [1i16, 2, 3, 4, 5, 6, 7, 8]
            .iter()
            .flat_map(|v| v.to_ne_bytes())
            .collect();
        let out = ToShare::default().convert(layout(48_000, 4, Sample::I16, true), &[&block], 2);
        assert_eq!(out, [1, 2, 5, 6]);
    }

    #[test]
    fn thirty_two_bit_integers_keep_their_top_sixteen_bits() {
        let block: Vec<u8> = [0x4000_0000i32, i32::MIN]
            .iter()
            .flat_map(|v| v.to_ne_bytes())
            .collect();
        let out = ToShare::default().convert(layout(48_000, 2, Sample::I32, true), &[&block], 1);
        assert_eq!(out, [0x4000, i16::MIN]);
    }

    #[test]
    fn a_short_buffer_gives_fewer_frames_and_no_read_past_it() {
        let left = f32_bytes(&[0.5, 0.5, 0.5]);
        let right = f32_bytes(&[0.5]);
        let out = ToShare::default().convert(
            layout(48_000, 2, Sample::F32, false),
            &[&left, &right],
            3,
        );
        assert_eq!(out.len(), 2);
        // A missing buffer gives nothing at all.
        let out =
            ToShare::default().convert(layout(48_000, 2, Sample::F32, false), &[&left], 3);
        assert!(out.is_empty());
    }

    #[test]
    fn a_block_that_says_nothing_gives_nothing() {
        let out = ToShare::default().convert(layout(0, 2, Sample::F32, false), &[], 10);
        assert!(out.is_empty());
        let out = ToShare::default().convert(layout(48_000, 0, Sample::F32, false), &[], 10);
        assert!(out.is_empty());
    }

    #[test]
    fn another_rate_comes_out_at_48k_over_a_stream_of_blocks() {
        // A second of 24 kHz in 10 ms blocks.
        let mut to_share = ToShare::default();
        let block = f32_bytes(&[0.25; 240]);
        let mut frames = 0;
        let mut last = Vec::new();
        for _ in 0..100 {
            last = to_share.convert(layout(24_000, 1, Sample::F32, false), &[&block], 240);
            frames += last.len() / 2;
        }
        // All but the resampler's few samples of delay.
        assert!((47_900..=48_000).contains(&frames), "{frames}");
        // A steady level passes unchanged, the same on both sides.
        assert!(last.iter().all(|&s| (s - 8192).abs() <= 2), "{last:?}");
    }

    #[test]
    fn a_change_of_rate_starts_the_conversion_again() {
        let mut to_share = ToShare::default();
        let block = f32_bytes(&[0.25; 480]);
        let at_48k = to_share.convert(layout(48_000, 1, Sample::F32, false), &[&block], 480);
        assert_eq!(at_48k.len(), 960);
        let at_16k = to_share.convert(layout(16_000, 1, Sample::F32, false), &[&block], 480);
        // 480 frames at 16 kHz are 1,440 at 48 kHz, less the new delay.
        assert!((1_300..=1_440).contains(&(at_16k.len() / 2)), "{}", at_16k.len());
    }
}
