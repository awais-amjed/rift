//! Playing 16-bit samples on a device, through Apple's output unit, which
//! converts them to whatever rate and format the device runs at.

use super::ring::{ring, Reader, Writer};
use super::sys::*;
use super::unit::{pcm16, Unit};
use super::{devices, Direction};
use std::ffi::c_void;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

/// What is played: 16-bit interleaved samples at `rate`, `channels` to a
/// frame.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct Format {
    pub rate: u32,
    pub channels: u16,
}

/// Where an output plays.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Target {
    /// The system default, followed as it changes.
    Default,
    /// One device, until it goes.
    Device(AudioObjectID),
}

impl Target {
    /// The device WebRTC lists as `device_id` (`listing::means_default` for
    /// none), or None when that device is not there now.
    pub(crate) fn chosen(device_id: Option<&str>) -> Option<Target> {
        if super::listing::means_default(device_id) {
            return Some(Target::Default);
        }
        device_id
            .and_then(|uid| devices::find(Direction::Output, uid))
            .map(Target::Device)
    }

    /// [`Target::chosen`], or the default when the chosen device is gone,
    /// said in the log under `who`.
    pub(crate) fn chosen_or_default(device_id: Option<&str>, who: &str) -> Target {
        Target::chosen(device_id).unwrap_or_else(|| {
            log::warn!(
                "{who}: no output {}, playing on the default",
                device_id.unwrap_or_default()
            );
            Target::Default
        })
    }
}

/// How long a device may go without asking for sound before it is taken to
/// have stopped: a device that is unplugged, or taken over, stops asking.
const STALL: Duration = Duration::from_secs(1);

/// What the real-time callback and the owner both see.
#[derive(Default)]
struct Counts {
    /// Times the device has asked for sound.
    callbacks: AtomicU64,
}

/// What only the real-time callback touches.
struct Rendering {
    reader: Reader,
    counts: Arc<Counts>,
}

/// A stream playing on a device until dropped. What is written is played in
/// order; when nothing is waiting the device plays silence.
pub(crate) struct Output {
    unit: Option<Unit>,
    rendering: *mut Rendering,
    writer: Writer,
    counts: Arc<Counts>,
    /// Channels written, and channels opened: mono is opened as stereo and
    /// copied to both sides, since a one-channel stream plays on the left
    /// speaker alone.
    channels: usize,
    opened: usize,
    widened: Vec<i16>,
    device: Option<AudioObjectID>,
    seen: (u64, Instant),
}

impl Output {
    /// Opens `target` for `format`, holding at most `hold` of sound waiting.
    pub(crate) fn open(target: Target, format: Format, hold: Duration) -> Result<Output, String> {
        let channels = usize::from(format.channels.max(1));
        let opened = channels.max(2);
        let frames = (u128::from(format.rate) * hold.as_millis() / 1000).max(1) as usize;
        let (writer, reader) = ring(frames * opened);
        let counts = Arc::new(Counts::default());
        let sub_type = match target {
            Target::Default => kAudioUnitSubType_DefaultOutput,
            Target::Device(_) => kAudioUnitSubType_HALOutput,
        };
        let device = match target {
            Target::Default => None,
            Target::Device(id) => Some(id),
        };
        let mut output = Output {
            unit: Some(Unit::new(sub_type)?),
            rendering: Box::into_raw(Box::new(Rendering {
                reader,
                counts: Arc::clone(&counts),
            })),
            writer,
            counts,
            channels,
            opened,
            widened: Vec::new(),
            device,
            seen: (0, Instant::now()),
        };
        let unit = output.unit.as_mut().expect("just made");
        if let Some(id) = device {
            unit.set(
                "choosing the output",
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &id,
            )?;
        }
        unit.set(
            "setting the output's format",
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input,
            0,
            &pcm16(f64::from(format.rate), opened as u32),
        )?;
        let callback = AURenderCallbackStruct {
            inputProc: render,
            inputProcRefCon: output.rendering.cast::<c_void>(),
        };
        unit.set(
            "setting the output's callback",
            kAudioUnitProperty_SetRenderCallback,
            kAudioUnitScope_Input,
            0,
            &callback,
        )?;
        unit.initialize()?;
        unit.start()?;
        output.seen = (0, Instant::now());
        Ok(output)
    }

    /// Queues `samples` (interleaved, in the channels it was opened for), as
    /// many whole frames as there is room for, and answers how many samples
    /// that was.
    pub(crate) fn write(&mut self, samples: &[i16]) -> usize {
        let frames = (samples.len() / self.channels).min(self.room_frames());
        let samples = &samples[..frames * self.channels];
        if self.channels == self.opened {
            self.writer.push(samples);
        } else {
            self.widened.clear();
            self.widened.extend(samples.iter().flat_map(|&s| [s, s]));
            self.writer.push(&self.widened);
        }
        samples.len()
    }

    /// Frames waiting to be played.
    pub(crate) fn queued_frames(&self) -> usize {
        self.writer.waiting() / self.opened
    }

    /// Frames there is room for.
    pub(crate) fn room_frames(&self) -> usize {
        self.writer.room() / self.opened
    }

    /// Whether the device is still playing what it is given: false once it
    /// is unplugged, or has not asked for sound for a second. The default
    /// output moves to the new default by itself, so only a device of its own
    /// is asked whether it is there; either can stall.
    pub(crate) fn healthy(&mut self) -> bool {
        if self.device.is_some_and(|id| !devices::is_alive(id)) {
            return false;
        }
        let callbacks = self.counts.callbacks.load(Ordering::Relaxed);
        if callbacks != self.seen.0 {
            self.seen = (callbacks, Instant::now());
        }
        self.seen.1.elapsed() < STALL
    }
}

impl Drop for Output {
    fn drop(&mut self) {
        // The unit first: once it is stopped nothing calls `render` again.
        self.unit = None;
        // SAFETY: made by Box::into_raw in `open`, and only the stopped
        // unit held it.
        drop(unsafe { Box::from_raw(self.rendering) });
    }
}

/// The device asking for `frames` frames, on CoreAudio's real-time thread:
/// what is waiting, then silence. Takes no lock and allocates nothing.
unsafe extern "C" fn render(
    refcon: *mut c_void,
    flags: *mut u32,
    _time: *const AudioTimeStamp,
    _bus: u32,
    _frames: u32,
    data: *mut AudioBufferList,
) -> OSStatus {
    // SAFETY: `refcon` is the Rendering `open` made, which outlives the unit,
    // and only this callback touches it.
    let rendering = unsafe { &mut *refcon.cast::<Rendering>() };
    rendering.counts.callbacks.fetch_add(1, Ordering::Relaxed);
    if data.is_null() {
        return 0;
    }
    // SAFETY: CoreAudio's list of `mNumberBuffers` buffers, each of
    // `mDataByteSize` writable bytes of our 16-bit format.
    let mut silent = true;
    unsafe {
        let count = (*data).mNumberBuffers as usize;
        let buffers = (*data).mBuffers.as_mut_ptr();
        for index in 0..count {
            let buffer = &mut *buffers.add(index);
            if buffer.mData.is_null() {
                continue;
            }
            let out = std::slice::from_raw_parts_mut(
                buffer.mData.cast::<i16>(),
                buffer.mDataByteSize as usize / 2,
            );
            let got = rendering.reader.pop(out);
            out[got..].fill(0);
            silent &= got == 0;
        }
        if silent && !flags.is_null() {
            *flags |= kAudioUnitRenderAction_OutputIsSilence;
        }
    }
    0
}
