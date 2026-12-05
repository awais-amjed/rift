//! macOS: a stereo stream on the chosen output through CoreAudio
//! (`coreaudio::Output`), which converts 48 kHz 16-bit stereo to the device's
//! own format, the way the mic test plays you back.
//!
//! On "System default" it plays on the default and moves with it by itself,
//! as WebRTC's own "default" entry moves the call. On a device of its own it
//! stays there until that device goes, then plays on the default.

use super::drift::Drift;
use super::hold::{to_write, HELD_SAMPLES, STEADY_SAMPLES};
use super::{output_changes, Gain, CHANNELS, SAMPLE_RATE};
use crate::coreaudio::{Format, Output, Target};
use std::sync::mpsc::Receiver;
use std::time::{Duration, Instant};

pub(crate) const PLAYS: bool = true;

const FORMAT: Format = Format {
    rate: SAMPLE_RATE,
    channels: CHANNELS as u16,
};

/// What the output can hold: more than [`HELD_SAMPLES`], which is the limit
/// written to, so the limit is always the one that binds.
const HOLD: Duration = Duration::from_millis(100);
const _: () = assert!(HELD_SAMPLES * 1000 / (SAMPLE_RATE * CHANNELS) as usize <= 100);

/// How often to ask whether the output still plays, in frames: ten times a
/// second. Asking reads a property of the device.
const HEALTH_LOOK_FRAMES: u32 = 10;

/// Outputs in a row that stopped playing before giving up on the sound: one
/// is a device unplugged, and the next opens on the default.
const FAILURES_TO_GIVE_UP: u32 = 3;

/// How long an output has to have played before its failures are forgotten.
const PROVEN: Duration = Duration::from_secs(5);

/// A started stream, and the output change it was opened for.
struct Playing {
    change: u64,
    output: Output,
    drift: Drift,
    opened: Instant,
    /// On the system default, which moves by itself and can go quiet for
    /// seconds while it does (Bluetooth headphones connecting).
    on_default: bool,
}

impl Playing {
    fn open(change: u64, device_id: Option<&str>) -> Result<Playing, String> {
        let target = Target::chosen_or_default(device_id, "watching");
        Ok(Playing {
            change,
            on_default: matches!(target, Target::Default),
            output: Output::open(target, FORMAT, HOLD)?,
            drift: Drift::new(STEADY_SAMPLES),
            opened: Instant::now(),
        })
    }

    fn play(&mut self, frame: &[i16], gain: f32) {
        let queued = self.output.queued_frames() * CHANNELS as usize;
        let frame = self.drift.adjust(frame, queued);
        let written = to_write(&frame, queued, gain);
        if !written.is_empty() {
            self.output.write(&written);
        }
    }
}

pub(super) fn run(frames: Receiver<Vec<i16>>, gain: &Gain) -> Result<(), String> {
    let mut playing: Option<Playing> = None;
    let mut failures = 0;
    // Stalls since the output last proved itself, the default's included:
    // logged at 1, 2, 4, 8... so a default that stays quiet does not fill
    // the log.
    let mut stalls: u32 = 0;
    let mut played: u32 = 0;
    // Each frame is 10 ms; the feed ends, and with it this, when the share
    // stops playing.
    while let Ok(frame) = frames.recv() {
        played = played.wrapping_add(1);
        if let Some(current) = playing.as_mut() {
            if current.change != output_changes() {
                playing = None;
            } else if played % HEALTH_LOOK_FRAMES == 0 {
                if current.output.healthy() {
                    if current.opened.elapsed() >= PROVEN {
                        failures = 0;
                        stalls = 0;
                    }
                } else {
                    // The default is opened again, but never given up on:
                    // that sends the share's sound back through the call.
                    if !current.on_default {
                        failures += 1;
                    }
                    stalls = stalls.saturating_add(1);
                    if stalls.is_power_of_two() {
                        log::warn!("watching: the output stopped playing ({stalls} in a row)");
                    }
                    if failures >= FAILURES_TO_GIVE_UP {
                        return Err("the output keeps stopping".to_string());
                    }
                    playing = None;
                }
            }
        }
        let current = match playing.as_mut() {
            Some(current) => current,
            None => {
                let (change, device) = super::output();
                playing.insert(Playing::open(change, device.as_deref())?)
            }
        };
        current.play(&frame, gain.get());
    }
    Ok(())
}
