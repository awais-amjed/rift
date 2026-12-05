//! Reading a device's first channel as 16-bit samples, through Apple's output
//! unit with its input side on. The unit converts the format but not the
//! rate of what it records, so samples come at the device's own rate
//! ([`Input::rate`]); `Resampler` takes them to another.

use super::devices;
use super::ring::{ring, Reader, Writer};
use super::sys::*;
use super::unit::{pcm16, Unit};
use std::cell::UnsafeCell;
use std::ffi::c_void;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

/// The unit's input and output elements.
const INPUT_ELEMENT: u32 = 1;
const OUTPUT_ELEMENT: u32 = 0;

/// How long a device may go without handing anything over before it is taken
/// to have stopped.
const STALL: Duration = Duration::from_secs(1);

/// The fewest frames the render buffer holds: 170 ms at 48 kHz, where a
/// device's block is usually 512 frames or less.
const BUFFER_FRAMES: u32 = 8192;

#[derive(Default)]
struct Counts {
    /// Blocks rendered: what tells a microphone still recording, so a device
    /// whose every block fails to render (its rate changed under the unit)
    /// counts as stopped.
    callbacks: AtomicU64,
    /// Blocks that would not render.
    failed: AtomicU64,
    /// Blocks the device handed over that did not fit: more than the unit
    /// said it would ever hand over at once, or a full queue.
    dropped: AtomicU64,
}

/// What only the real-time callback touches.
struct Capturing {
    unit: AudioUnit,
    writer: Writer,
    /// Where the unit renders into, sized before the unit starts.
    buffer: UnsafeCell<Vec<i16>>,
    counts: Arc<Counts>,
}

/// A device being read until dropped.
pub(crate) struct Input {
    unit: Option<Unit>,
    capturing: *mut Capturing,
    reader: Reader,
    counts: Arc<Counts>,
    device: AudioObjectID,
    rate: u32,
    seen: (u64, Instant),
}

impl Input {
    /// Starts reading `device`, holding at most `hold` of what it records
    /// until [`Input::read`] takes it.
    ///
    /// Nothing device-wide is changed — not its rate, not its buffer size —
    /// so a call's engine reading the same device carries on as it was.
    pub(crate) fn open(device: AudioObjectID, hold: Duration) -> Result<Input, String> {
        let unit = Unit::new(kAudioUnitSubType_HALOutput)?;
        unit.set(
            "turning the input on",
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Input,
            INPUT_ELEMENT,
            &1u32,
        )?;
        unit.set(
            "turning the output off",
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Output,
            OUTPUT_ELEMENT,
            &0u32,
        )?;
        unit.set(
            "choosing the microphone",
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &device,
        )?;
        let hardware: AudioStreamBasicDescription = unit.get(
            "reading the microphone's format",
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input,
            INPUT_ELEMENT,
        )?;
        let rate = hardware.mSampleRate.round() as u32;
        if rate == 0 {
            return Err("the microphone reports no sample rate".to_string());
        }
        unit.set(
            "setting the microphone's format",
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Output,
            INPUT_ELEMENT,
            &pcm16(f64::from(rate), 1),
        )?;
        let frames = (u128::from(rate) * hold.as_millis() / 1000).max(1) as usize;
        let (writer, reader) = ring(frames);
        let counts = Arc::new(Counts::default());
        let raw = unit.raw();
        let mut input = Input {
            unit: Some(unit),
            capturing: Box::into_raw(Box::new(Capturing {
                unit: raw,
                writer,
                buffer: UnsafeCell::new(Vec::new()),
                counts: Arc::clone(&counts),
            })),
            reader,
            counts,
            device,
            rate,
            seen: (0, Instant::now()),
        };
        let unit = input.unit.as_mut().expect("just made");
        let callback = AURenderCallbackStruct {
            inputProc: on_input,
            inputProcRefCon: input.capturing.cast::<c_void>(),
        };
        unit.set(
            "setting the microphone's callback",
            kAudioOutputUnitProperty_SetInputCallback,
            kAudioUnitScope_Global,
            0,
            &callback,
        )?;
        unit.initialize()?;
        let most: u32 = unit
            .get(
                "reading the largest block",
                kAudioUnitProperty_MaximumFramesPerSlice,
                kAudioUnitScope_Global,
                0,
            )
            .unwrap_or(4096);
        // Room for far more than the unit hands over now: the block size is the
        // device's, and anything else using it (a recorder, the call's engine)
        // may raise it while this reads.
        // SAFETY: the unit has not started, so the callback is not running and
        // this is the only access to the buffer.
        unsafe { *(*input.capturing).buffer.get() = vec![0; most.max(BUFFER_FRAMES) as usize] };
        unit.start()?;
        input.seen = (0, Instant::now());
        log::info!(
            "coreaudio: reading {} at {rate} Hz",
            devices::name_of(device)
        );
        Ok(input)
    }

    /// The rate samples come at: the device's own.
    pub(crate) fn rate(&self) -> u32 {
        self.rate
    }

    /// Moves everything recorded so far onto the end of `into`.
    pub(crate) fn read(&mut self, into: &mut Vec<i16>) {
        let start = into.len();
        into.resize(start + self.reader.waiting(), 0);
        let got = self.reader.pop(&mut into[start..]);
        into.truncate(start + got);
    }

    /// Whether the device is still recording: false once it is unplugged, or
    /// has handed nothing over for a second.
    pub(crate) fn healthy(&mut self) -> bool {
        if !devices::is_alive(self.device) {
            return false;
        }
        let callbacks = self.counts.callbacks.load(Ordering::Relaxed);
        if callbacks != self.seen.0 {
            self.seen = (callbacks, Instant::now());
        }
        self.seen.1.elapsed() < STALL
    }

    /// Blocks lost because they did not fit, since it opened.
    pub(crate) fn dropped(&self) -> u64 {
        self.counts.dropped.load(Ordering::Relaxed)
    }

    /// Blocks that would not render, since it opened.
    pub(crate) fn failed(&self) -> u64 {
        self.counts.failed.load(Ordering::Relaxed)
    }
}

impl Drop for Input {
    fn drop(&mut self) {
        // The unit first: once it is stopped nothing calls `on_input` again.
        self.unit = None;
        // SAFETY: made by Box::into_raw in `open`, and only the stopped unit
        // held it.
        drop(unsafe { Box::from_raw(self.capturing) });
    }
}

/// The device has `frames` frames recorded, on CoreAudio's real-time thread:
/// render them into the buffer and queue them. Takes no lock and allocates
/// nothing.
unsafe extern "C" fn on_input(
    refcon: *mut c_void,
    flags: *mut u32,
    time: *const AudioTimeStamp,
    bus: u32,
    frames: u32,
    _data: *mut AudioBufferList,
) -> OSStatus {
    // SAFETY: `refcon` is the Capturing `open` made, which outlives the unit,
    // and only this callback touches it once the unit has started.
    let capturing = unsafe { &mut *refcon.cast::<Capturing>() };
    let buffer = capturing.buffer.get_mut();
    let wanted = frames as usize;
    if wanted > buffer.len() {
        capturing.counts.dropped.fetch_add(1, Ordering::Relaxed);
        return 0;
    }
    let mut list = AudioBufferList {
        mNumberBuffers: 1,
        mBuffers: [AudioBuffer {
            mNumberChannels: 1,
            mDataByteSize: (wanted * 2) as u32,
            mData: buffer.as_mut_ptr().cast::<c_void>(),
        }],
    };
    // SAFETY: the unit this callback belongs to, CoreAudio's own flags and
    // time, and a list over `wanted` writable samples.
    let status = unsafe { AudioUnitRender(capturing.unit, flags, time, bus, frames, &mut list) };
    if status != 0 {
        capturing.counts.failed.fetch_add(1, Ordering::Relaxed);
        return status;
    }
    capturing.counts.callbacks.fetch_add(1, Ordering::Relaxed);
    if capturing.writer.push(&buffer[..wanted]) < wanted {
        capturing.counts.dropped.fetch_add(1, Ordering::Relaxed);
    }
    0
}
