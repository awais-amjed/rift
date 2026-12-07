//! Windows: a stereo render stream on the chosen output through WASAPI, in
//! shared mode, which converts 48 kHz 16-bit stereo to whatever the device
//! mixes at, the way the mic test plays you back.

use super::drift::Drift;
use super::hold::{to_write, STEADY_SAMPLES};
use super::{output_changes, Gain, CHANNELS, SAMPLE_RATE};
use crate::cue::le_bytes;
use std::sync::mpsc::Receiver;
use wasapi::{
    AudioClient, AudioRenderClient, DeviceEnumerator, Direction, SampleType, StreamMode, WaveFormat,
};

pub(crate) const PLAYS: bool = true;

/// One second, in the 100 ns units WASAPI counts in: the buffer's size, of
/// which no more than `hold::HELD_SAMPLES` is used (counted from the stream's
/// padding).
const BUFFER_DURATION_HNS: i64 = 10_000_000;

/// Failures in a row, of an output that opened, before giving up on the
/// sound: one is a device unplugged or reset, and the next frame opens the
/// output again.
const FAILURES_TO_GIVE_UP: u32 = 3;

/// How often a share playing on Windows' default asks whether the default has
/// moved, in frames: once a second. WebRTC's device module, which plays the
/// call, is moved to the new default by the call itself (`LiveKitCubit`), so
/// the share has to follow too, or a headset Windows makes the default
/// mid-call plays the call and not the share, or the share and not the call.
const DEFAULT_LOOK_FRAMES: u32 = 100;

pub(super) fn run(frames: Receiver<Vec<i16>>, gain: &Gain) -> Result<(), String> {
    // See `audio_endpoints::list` on why the result is not checked.
    let _ = wasapi::initialize_mta().ok();
    let mut output: Option<Output> = None;
    let ended = play_until_fed(&frames, gain, &mut output);
    if let Some(playing) = output {
        playing.stop();
    }
    ended
}

/// Plays each frame until the feed ends (Ok), or the output will not open
/// or keeps failing.
fn play_until_fed(
    frames: &Receiver<Vec<i16>>,
    gain: &Gain,
    output: &mut Option<Output>,
) -> Result<(), String> {
    let mut failures = 0;
    let mut played: u32 = 0;
    // Each frame is 10 ms; the feed ends, and with it this, when the share
    // stops playing.
    while let Ok(frame) = frames.recv() {
        let default_look = played % DEFAULT_LOOK_FRAMES == DEFAULT_LOOK_FRAMES - 1;
        let stale = match output.as_ref() {
            None => true,
            Some(playing) => {
                playing.change != output_changes()
                    || (default_look
                        && default_moved(playing.on_default.as_deref(), default_id().as_deref()))
            }
        };
        if stale {
            if let Some(old) = output.take() {
                old.stop();
            }
            let (change, device) = super::output();
            *output = Some(Output::open(change, device.as_deref())?);
        }
        let Some(playing) = output.as_mut() else {
            continue;
        };
        played = played.saturating_add(1);
        let result = playing
            .play(&frame, gain.get())
            .and_then(|()| failure_for_test(played));
        match result {
            Ok(()) => failures = 0,
            Err(message) => {
                log::warn!("watching: playing the sound failed: {message}");
                failures += 1;
                if failures >= FAILURES_TO_GIVE_UP {
                    return Err(format!("playing the sound failed: {message}"));
                }
                if let Some(old) = output.take() {
                    old.stop();
                }
            }
        }
    }
    Ok(())
}

/// Debug builds only: `RIFT_WATCH_SOUND_FAIL_AFTER=<n>` fails every frame
/// after a player's n-th, as a broken output would, so the share going back
/// to the call can be seen in the app.
#[cfg(debug_assertions)]
fn failure_for_test(played: u32) -> Result<(), String> {
    static AFTER: std::sync::OnceLock<Option<u32>> = std::sync::OnceLock::new();
    let after = AFTER.get_or_init(|| {
        std::env::var("RIFT_WATCH_SOUND_FAIL_AFTER")
            .ok()?
            .parse()
            .ok()
    });
    match after {
        Some(after) if played > *after => Err(format!("RIFT_WATCH_SOUND_FAIL_AFTER={after}")),
        _ => Ok(()),
    }
}

#[cfg(not(debug_assertions))]
fn failure_for_test(_played: u32) -> Result<(), String> {
    Ok(())
}

/// A started render stream, and the output change it was opened for.
struct Output {
    change: u64,
    /// The default's id, when this plays on the default rather than on a
    /// device of its own: what [`default_moved`] holds it against.
    on_default: Option<String>,
    client: AudioClient,
    render: AudioRenderClient,
    drift: Drift,
}

impl Output {
    /// On the output WebRTC lists as `device_id` (the default when None, or
    /// when it is not there any more), 48 kHz 16-bit stereo, which shared mode
    /// converts to the device's own format.
    fn open(change: u64, device_id: Option<&str>) -> Result<Output, String> {
        let chosen = device_id.and_then(|id| {
            let device = crate::audio_endpoints::device_by_id(&Direction::Render, id).ok();
            if device.is_none() {
                log::warn!("watching: no output {id}, playing on the default");
            }
            device
        });
        let on_default = chosen.is_none();
        let device = match chosen {
            Some(device) => device,
            None => DeviceEnumerator::new()
                .and_then(|enumerator| enumerator.get_default_device(&Direction::Render))
                .map_err(|e| format!("no output: {e:?}"))?,
        };
        let on_default = if on_default {
            device.get_id().ok()
        } else {
            None
        };
        let mut client = device
            .get_iaudioclient()
            .map_err(|e| format!("could not open the output: {e:?}"))?;
        let format = WaveFormat::new(
            16,
            16,
            &SampleType::Int,
            SAMPLE_RATE as usize,
            CHANNELS as usize,
            None,
        );
        let mode = StreamMode::PollingShared {
            autoconvert: true,
            buffer_duration_hns: BUFFER_DURATION_HNS,
        };
        client
            .initialize_client(&format, &Direction::Render, &mode)
            .map_err(|e| format!("the output refused the format: {e:?}"))?;
        let render = client
            .get_audiorenderclient()
            .map_err(|e| format!("no render client: {e:?}"))?;
        client
            .start_stream()
            .map_err(|e| format!("the output would not start: {e:?}"))?;
        log::info!(
            "watching: playing the sound on {}",
            device.get_friendlyname().unwrap_or_default()
        );
        Ok(Output {
            change,
            on_default,
            client,
            render,
            drift: Drift::new(STEADY_SAMPLES),
        })
    }

    fn play(&mut self, frame: &[i16], gain: f32) -> Result<(), String> {
        let queued = self
            .client
            .get_current_padding()
            .map_err(|e| format!("{e:?}"))? as usize
            * CHANNELS as usize;
        let frame = self.drift.adjust(frame, queued);
        let written = to_write(&frame, queued, gain);
        if written.is_empty() {
            return Ok(());
        }
        self.render
            .write_to_device(written.len() / CHANNELS as usize, &le_bytes(&written), None)
            .map_err(|e| format!("{e:?}"))
    }

    fn stop(self) {
        let _ = self.client.stop_stream();
    }
}

/// Windows' default output now, quietly: asked once a second, and a moment
/// with no default (the last device unplugged) is not worth a line each time.
fn default_id() -> Option<String> {
    DeviceEnumerator::new()
        .ok()?
        .get_default_device(&Direction::Render)
        .ok()?
        .get_id()
        .ok()
}

/// Whether a player opened on the default `opened` should move to `now`.
/// Not when it plays on a device of its own (no `opened`), nor while there is
/// no default to move to.
fn default_moved(opened: Option<&str>, now: Option<&str>) -> bool {
    matches!((opened, now), (Some(opened), Some(now)) if opened != now)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn moves_only_from_the_default_to_another_default() {
        assert!(default_moved(Some("a"), Some("b")));
        assert!(!default_moved(Some("a"), Some("a")));
        // A device of its own stays, and so does the default with none to go to.
        assert!(!default_moved(None, Some("b")));
        assert!(!default_moved(Some("a"), None));
    }
}
