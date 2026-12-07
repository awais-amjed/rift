//! macOS: reading the microphone through CoreAudio (`coreaudio::Input`), at
//! the device's own rate since CoreAudio does not convert what it records,
//! resampled to the rate the processing works in, and played back on the
//! chosen output (`coreaudio::Output`).
//!
//! The device arrives as WebRTC names it, its UID; WebRTC's own "default"
//! entry, and no device at all, both mean the system default input, read
//! where it is when the test starts. Nothing device-wide is changed, so a
//! call's engine on the same microphone is not disturbed.

use super::{for_playback, stopped, Cleaner, Playback, SAMPLE_RATE};
use crate::coreaudio::{self, Direction, Format, Input, Microphone, Output, Resampler, Target};
use crate::frb_generated::StreamSink;
use std::sync::mpsc::Receiver;
use std::thread;
use std::time::{Duration, Instant};

const POLL: Duration = Duration::from_millis(10);

/// How often the permission is read again while macOS's prompt may be up.
const ASK_POLL: Duration = Duration::from_secs(1);

/// How much the device may record before it is read: a second, far more than
/// a late wake needs.
const READ_HOLD: Duration = Duration::from_secs(1);

/// How far behind the voice its playback may fall, in frames: 100 ms, as on
/// Windows, where the output is also emptied in gulps of its own size.
const MAX_QUEUED_FRAMES: usize = SAMPLE_RATE as usize / 10;

/// Silence put ahead of the voice when the output holds nothing — at the
/// start, and after it ran dry: 30 ms, so a packet arriving late is not a
/// click (Windows' lesson).
const CUSHION_FRAMES: usize = SAMPLE_RATE as usize * 3 / 100;

/// What the output can hold: the most the voice may queue, and a cushion's
/// slack.
const OUTPUT_HOLD: Duration = Duration::from_millis(150);

pub(super) fn run(
    device_id: Option<&str>,
    playback: Option<&Playback>,
    sink: &StreamSink<Vec<i16>>,
    stop: &Receiver<()>,
) -> Result<(), String> {
    // Not asked yet: opening the device brings up macOS's prompt, and the
    // device records silence until it is answered, so the answer is watched
    // for. A refusal ends the test saying why; an allowance opens the device
    // again, in case the one already open stays silent.
    let mut asking = match coreaudio::microphone() {
        Microphone::Refused => return Err(refused()),
        Microphone::NotAsked => true,
        Microphone::Allowed => false,
    };
    loop {
        let mut input = Input::open(microphone(device_id)?, READ_HOLD)?;
        let result = read(&mut input, playback, sink, stop, asking);
        if input.dropped() > 0 || input.failed() > 0 {
            log::warn!(
                "mic test: {} blocks lost from the microphone, {} would not render",
                input.dropped(),
                input.failed()
            );
        }
        match result? {
            Ended::Allowed => asking = false,
            Ended::Done => return Ok(()),
        }
    }
}

fn refused() -> String {
    "Rift is not allowed to use the microphone: \
     System Settings, Privacy & Security, Microphone"
        .to_string()
}

/// Why [`read`] ended without an error.
enum Ended {
    /// Told to stop, or Dart stopped listening.
    Done,
    /// The microphone was allowed while the test asked.
    Allowed,
}

/// Reads until told to stop, Dart stops listening, the microphone goes, or,
/// while `asking`, the prompt is answered.
fn read(
    input: &mut Input,
    playback: Option<&Playback>,
    sink: &StreamSink<Vec<i16>>,
    stop: &Receiver<()>,
    asking: bool,
) -> Result<Ended, String> {
    let mut output = match playback {
        Some(playback) => Some(open_output(playback)?),
        None => None,
    };
    let mut resampler = Resampler::new(input.rate(), SAMPLE_RATE);
    let mut cleaner = Cleaner::new();
    let mut recorded = Vec::new();
    let mut at_rate = Vec::new();
    let mut asked = Instant::now();
    loop {
        if stopped(stop) {
            return Ok(Ended::Done);
        }
        if asking && asked.elapsed() >= ASK_POLL {
            asked = Instant::now();
            match coreaudio::microphone() {
                Microphone::Refused => return Err(refused()),
                Microphone::Allowed => return Ok(Ended::Allowed),
                Microphone::NotAsked => {}
            }
        }
        // Unplugged, or taken away. Said, so the test ends rather than
        // standing frozen at its last level.
        if !input.healthy() {
            return Err("the microphone stopped".to_string());
        }
        recorded.clear();
        input.read(&mut recorded);
        at_rate.clear();
        resampler.process(&recorded, &mut at_rate);
        let samples = cleaner.clean(&at_rate);
        if !samples.is_empty() {
            if let Some(playback) = playback {
                keep_playing(&mut output, playback);
            }
            if let (Some(out), Some(playback)) = (output.as_mut(), playback) {
                play(out, &samples, playback.volume);
            }
            // Dart stopped listening: nothing left to read for.
            if sink.add(samples).is_err() {
                return Ok(Ended::Done);
            }
        }
        thread::sleep(POLL);
    }
}

/// The input WebRTC lists as `device_id`, or the system default.
fn microphone(device_id: Option<&str>) -> Result<coreaudio::sys::AudioObjectID, String> {
    if coreaudio::means_default(device_id) {
        return coreaudio::default_device(Direction::Input)
            .ok_or_else(|| "no microphone".to_string());
    }
    let uid = device_id.unwrap_or_default();
    coreaudio::find(Direction::Input, uid).ok_or_else(|| format!("no such microphone: {uid}"))
}

/// A stream for the voice on the chosen output, or the default when it is
/// not there any more: the test is about the microphone.
fn open_output(playback: &Playback) -> Result<Output, String> {
    let target = Target::chosen_or_default(playback.device_id.as_deref(), "mic test");
    let format = Format {
        rate: SAMPLE_RATE,
        channels: 1,
    };
    Output::open(target, format, OUTPUT_HOLD)
}

/// Opens the output again if the one playing went away; leaves the test
/// without playback, and says so, if none will open.
fn keep_playing(output: &mut Option<Output>, playback: &Playback) {
    if output.as_mut().is_none_or(|out| out.healthy()) {
        return;
    }
    *output = open_output(playback)
        .map_err(|e| log::warn!("mic test: no playback: {e}"))
        .ok();
}

/// Plays as much of `samples` as fits under [`MAX_QUEUED_FRAMES`], after a
/// cushion if the output ran dry.
fn play(output: &mut Output, samples: &[i16], volume: f32) {
    let queued = output.queued_frames();
    let room = MAX_QUEUED_FRAMES.saturating_sub(queued);
    let cushion = if queued == 0 { CUSHION_FRAMES } else { 0 };
    let mut played = vec![0; cushion.min(room)];
    played.extend(for_playback(samples, room - played.len(), volume));
    if !played.is_empty() {
        output.write(&played);
    }
}
