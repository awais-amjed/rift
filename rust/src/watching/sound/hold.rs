//! How much of a share's sound an output that reports what it holds is given:
//! Windows' render stream, which reports its padding, and the Mac's
//! (`coreaudio::Output`), which reports what waits for the device. Both are
//! emptied in gulps of the device's own size rather than a frame at a time,
//! so the limit is counted from what they hold, not set as their buffer: the
//! mic test's small buffer was often full when the next packet came, and the
//! voice was cut.

#![cfg_attr(not(any(windows, target_os = "macos")), allow(dead_code))]

use super::{playable, CHANNELS, SAMPLE_RATE};

/// The most the output may hold ahead of what is heard, in samples: 80 ms.
/// What it does hold is about 35 ([`CUSHION_SAMPLES`], `Drift`).
pub(super) const HELD_SAMPLES: usize = (SAMPLE_RATE * CHANNELS) as usize * 80 / 1000;

/// Silence put ahead of the sound when the output holds nothing, at the start
/// and after it ran dry: 30 ms. Without it a frame is played the moment it
/// lands, the output never holds more than one, and one that arrives late is
/// a click (the mic test's lesson).
pub(super) const CUSHION_SAMPLES: usize = (SAMPLE_RATE * CHANNELS) as usize * 30 / 1000;

/// What the output should stay under, on average: 40 ms.
pub(super) const STEADY_SAMPLES: usize = (SAMPLE_RATE * CHANNELS) as usize * 40 / 1000;

/// Room for more, in samples, while the output holds `queued` of `held`.
fn room(queued: usize, held: usize) -> usize {
    held.saturating_sub(queued)
}

/// What to write for `frame` while the output holds `queued` samples, at
/// `gain`: a cushion of silence first if it ran dry, then as much of the
/// frame as fits, in whole frames.
pub(super) fn to_write(frame: &[i16], queued: usize, gain: f32) -> Vec<i16> {
    let room = room(queued, HELD_SAMPLES);
    let cushion = if queued == 0 {
        CUSHION_SAMPLES.min(room)
    } else {
        0
    };
    let mut written = vec![0; cushion];
    written.extend(playable(frame, room - cushion, gain));
    written
}

#[cfg(test)]
mod tests {
    use super::*;

    const FRAME: usize = (SAMPLE_RATE * CHANNELS) as usize / 100;

    fn frame() -> Vec<i16> {
        (0..FRAME as i16).map(|i| i + 1).collect()
    }

    #[test]
    fn room_is_what_is_left_of_the_hold() {
        assert_eq!(room(0, HELD_SAMPLES), HELD_SAMPLES);
        assert_eq!(room(1000, HELD_SAMPLES), HELD_SAMPLES - 1000);
        assert_eq!(room(HELD_SAMPLES * 2, HELD_SAMPLES), 0);
    }

    #[test]
    fn an_empty_output_gets_the_cushion_then_the_frame() {
        let written = to_write(&frame(), 0, 1.0);
        assert_eq!(written.len(), CUSHION_SAMPLES + FRAME);
        assert!(written[..CUSHION_SAMPLES].iter().all(|&s| s == 0));
        assert_eq!(written[CUSHION_SAMPLES..], frame()[..]);
    }

    #[test]
    fn a_full_output_gets_nothing() {
        assert!(to_write(&frame(), HELD_SAMPLES, 1.0).is_empty());
        assert!(to_write(&frame(), HELD_SAMPLES + 480, 1.0).is_empty());
    }

    #[test]
    fn a_part_full_output_gets_whole_frames_of_what_fits() {
        // Room for 101 samples: 50 left-and-right pairs, no cushion.
        let written = to_write(&frame(), HELD_SAMPLES - 101, 1.0);
        assert_eq!(written, frame()[..100]);
        // Room for the whole frame: all of it, no cushion.
        assert_eq!(to_write(&frame(), HELD_SAMPLES - FRAME, 1.0), frame());
    }

    #[test]
    fn a_frame_fits_while_the_output_is_steady() {
        // The end of a frame that does not fit is cut off, which is a click.
        const SWING: usize = 2 * FRAME;
        const { assert!(STEADY_SAMPLES + SWING + FRAME <= HELD_SAMPLES) };
    }

    #[test]
    fn the_cushion_and_a_frame_fit_the_hold() {
        const { assert!(CUSHION_SAMPLES + FRAME <= HELD_SAMPLES) };
        assert_eq!(CUSHION_SAMPLES % CHANNELS as usize, 0, "left stays left");
    }

    #[test]
    fn the_frame_is_played_at_the_gain() {
        let written = to_write(&[100, -100], 0, 0.5);
        assert_eq!(written[CUSHION_SAMPLES..], [50, -50]);
    }
}
