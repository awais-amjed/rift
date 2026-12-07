//! macOS: a stream on the chosen output through CoreAudio
//! (`coreaudio::Output`), which converts the cue's format to the device's
//! and plays a mono cue on both sides.
//!
//! The device arrives as WebRTC names it, its UID; WebRTC's own "default"
//! entry, and no device at all, both mean the system default.

use super::{Controls, Cue};
use crate::coreaudio::{Format, Output, Target};
use std::sync::mpsc::Sender;
use std::thread;
use std::time::{Duration, Instant};

const POLL: Duration = Duration::from_millis(10);

/// How much of the cue waits for the device at most: a tenth of a second, so
/// a late wake does not run it dry.
const HOLD: Duration = Duration::from_millis(100);

/// How long the last of the cue may still be on its way through the device
/// once it has been handed over. Stopping sooner cuts its end off.
const TAIL: Duration = Duration::from_millis(100);

pub(super) fn run(
    device_id: Option<&str>,
    cue: &mut Cue,
    controls: &Controls,
    opened: &Sender<Result<(), String>>,
) -> Result<(), String> {
    let target = Target::chosen(device_id)
        .ok_or_else(|| format!("no such output: {}", device_id.unwrap_or_default()))?;
    let format = Format {
        rate: cue.rate,
        channels: cue.channels,
    };
    let mut output = Output::open(target, format, HOLD)?;
    let _ = opened.send(Ok(()));

    let channels = usize::from(cue.channels);
    let mut buffer = Vec::new();
    let mut ended = false;
    let mut handed_over: Option<Instant> = None;
    loop {
        if controls.stopped() {
            return Ok(());
        }
        if !output.healthy() {
            return Err("the output went away".to_string());
        }
        if !ended {
            let room = output.room_frames();
            if room > 0 {
                buffer.resize(room * channels, 0);
                let written = cue.fill(&mut buffer, controls.volume());
                if written == 0 {
                    ended = true;
                } else {
                    output.write(&buffer[..written]);
                }
            }
        }
        if ended && output.queued_frames() == 0 {
            let since = *handed_over.get_or_insert_with(Instant::now);
            if since.elapsed() >= TAIL {
                return Ok(());
            }
        }
        thread::sleep(POLL);
    }
}
