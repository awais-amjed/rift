//! H264 and H265 on the Mac's hardware encoder, through VideoToolbox
//! (`native/mac_share/vt_encoder.c`): the Mac's [`Session`], beside FFmpeg's
//! on Linux and Windows, so the worker, the rate gate, the step-down and the
//! codec ladder run on it unchanged.
//!
//! LiveKit's own encoder on the Mac is VideoToolbox too (libwebrtc's
//! `RTCVideoEncoderH264`), but it takes raw pictures, so a share's picture
//! came to the CPU and went through libwebrtc's frame dropper, and a share
//! could not be held to WebRTC's target the way the other platforms' are
//! (`rate_gate.rs`). Here a ScreenCaptureKit picture reaches the encoder as
//! its IOSurface (`capture_sck.rs`), scaled and converted on the GPU, and the
//! frames go out on the pre-encoded path like every other GPU share.
//!
//! The session runs in real time with nothing reordered and nothing held
//! back, on the hardware encoder only (a Mac without one shares in VP9, as a
//! PC does), with VideoToolbox's low-latency rate control where it takes it.
//! What comes out arrives on VideoToolbox's own thread and goes to the sink
//! from there, in Annex B (`vt_stream.rs`). Not yet driven on a Mac.
use super::timings::EncodeTimes;
use super::vt_stream::{self, later_than};
use super::worker::{self, EncodeError, Session, SharedSink, GOP_SECONDS};
use super::{
    Encoded, EncodedSink, EncoderInput, EncoderSettings, GpuCodec, KeyframeWanted, Parameters,
};
use crate::screenshare::mac_share::{self as ffi, RiftVtEncoder, RiftVtPacket};
use crate::screenshare::rate_gate;
use std::collections::VecDeque;
use std::ffi::{c_char, c_void};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, OnceLock};
use std::time::{Duration, Instant};

/// Pictures in the encoder whose send times are kept to time them by: far
/// more than real time ever holds, so a picture VideoToolbox dropped without
/// a word is soon forgotten.
const MOST_IN_FLIGHT: usize = 16;

/// What VideoToolbox's thread shares with the session.
struct Output {
    sink: SharedSink,
    state: Mutex<OutputState>,
    /// Why the encoder stopped working, once it has.
    failed: Mutex<Option<String>>,
    /// Pictures VideoToolbox dropped since the last report.
    dropped: AtomicU32,
}

struct OutputState {
    /// The last parameter sets, for a keyframe that came without them: the
    /// library hands over the format's with each one, so only in case.
    parameter_sets: Parameters,
    /// Each picture in the encoder: its timestamp, and when it went in and
    /// how long that took.
    sent: VecDeque<(i64, Instant, Duration)>,
    times: EncodeTimes,
}

/// A lock that a panic elsewhere did not leave unusable: these are taken on
/// VideoToolbox's thread, where a panic would end the process.
fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

impl Output {
    fn fail(&self, reason: String) {
        lock(&self.failed).get_or_insert(reason);
    }

    fn failed(&self) -> Option<String> {
        lock(&self.failed).clone()
    }

    /// A picture is going in now. Noted before the call, which VideoToolbox
    /// may answer on its own thread before it returns.
    fn note_sent(&self, timestamp_us: i64, at: Instant) {
        let mut state = lock(&self.state);
        if state.sent.len() >= MOST_IN_FLIGHT {
            state.sent.pop_front();
        }
        state.sent.push_back((timestamp_us, at, Duration::ZERO));
    }

    /// How long handing the picture in took, if it has not come out yet.
    fn note_took(&self, timestamp_us: i64, took: Duration) {
        let mut state = lock(&self.state);
        if let Some(sent) = state.sent.iter_mut().find(|sent| sent.0 == timestamp_us) {
            sent.2 = took;
        }
    }

    /// One picture out: to the sink, and its times counted.
    fn deliver(&self, packet: &RiftVtPacket) -> Result<(), String> {
        let came = Instant::now();
        // SAFETY: the library hands over `len` bytes and `set_count` sets,
        // each as long as it says, alive for this call.
        let data = unsafe { bytes(packet.data, packet.len) };
        let sets: Vec<&[u8]> = (0..packet.set_count.min(ffi::MOST_SETS))
            .map(|i| unsafe { bytes(packet.sets[i], packet.set_lens[i]) })
            .collect();
        let sets = if packet.keyframe != 0 { &sets[..] } else { &[] };
        let payload = vt_stream::annex_b(data, packet.length_size.max(0) as usize, sets)?;
        let (payload, keyframe) = {
            let mut state = lock(&self.state);
            let keyframe = packet.keyframe != 0 || state.parameter_sets.is_keyframe(&payload);
            (state.parameter_sets.complete(payload), keyframe)
        };
        lock(&self.sink).deliver(Encoded {
            payload: &payload,
            timestamp_us: packet.timestamp_us,
            keyframe,
        });
        let deliver = came.elapsed();
        let mut state = lock(&self.state);
        let sent = state
            .sent
            .iter()
            .position(|&(stamp, ..)| stamp == packet.timestamp_us);
        if let Some(at) = sent {
            let (_, went_in, send) = state.sent[at];
            // Older ones never came out: dropped, and said so on their own.
            state.sent.drain(..=at);
            let encode = came.duration_since(went_in).saturating_sub(send);
            state.times.add(send, encode, deliver);
        }
        if let Some(report) = state.times.report(Instant::now()) {
            log::info!(
                "encoder: VideoToolbox: send {:.1} ms, encode {:.1} ms, deliver {:.1} ms a \
                 picture over {} (longest {:.1}), {} dropped",
                report.send_ms,
                report.encode_ms,
                report.deliver_ms,
                report.pictures,
                report.longest_ms,
                self.dropped.swap(0, Ordering::Relaxed),
            );
        }
        Ok(())
    }
}

/// # Safety
/// `data` must point at `len` readable bytes, or `len` be 0.
unsafe fn bytes<'a>(data: *const u8, len: usize) -> &'a [u8] {
    if data.is_null() || len == 0 {
        &[]
    } else {
        std::slice::from_raw_parts(data, len)
    }
}

/// What VideoToolbox's thread calls with each picture.
extern "C" fn on_output(ctx: *mut c_void, status: i32, packet: *const RiftVtPacket) {
    // SAFETY: `ctx` is the session's `Output`, which outlives the encoder:
    // the session closes the encoder, and no call comes after that, before it
    // lets go of it.
    let output = unsafe { &*(ctx as *const Output) };
    if status != 0 {
        output.fail(format!("VideoToolbox failed a picture ({status})"));
        return;
    }
    // SAFETY: null, or a packet alive for this call.
    let Some(packet) = (unsafe { packet.as_ref() }) else {
        output.dropped.fetch_add(1, Ordering::Relaxed);
        return;
    };
    if let Err(reason) = output.deliver(packet) {
        output.fail(format!("VideoToolbox's picture did not read: {reason}"));
    }
}

/// VideoToolbox's encoder opened for a share, as the encoder thread drives it.
pub(super) struct VtSession {
    raw: *mut RiftVtEncoder,
    /// Read by VideoToolbox's thread until `raw` is closed.
    output: Box<Output>,
    settings: EncoderSettings,
    /// Whether the last picture was on the GPU, which the library keeps for a
    /// still screen's repeats; one from memory the worker keeps.
    repeatable: bool,
    /// The last timestamp the session was given: the next is later.
    last_timestamp: Option<i64>,
}

// SAFETY: the encoder is used from the one thread that owns the session; its
// output side is behind the locks in `Output`.
unsafe impl Send for VtSession {}

/// Opens VideoToolbox's hardware encoder for `settings`, delivering to `sink`.
pub(super) fn open(
    settings: &EncoderSettings,
    sink: SharedSink,
) -> Result<(VtSession, String), String> {
    ffi::hear_log();
    let start = worker::start_bitrate(settings);
    let config = vt_stream::vt_config(
        settings,
        start,
        rate_gate::encoder_buffer_bits(start),
        GOP_SECONDS,
    );
    let output = Box::new(Output {
        sink,
        state: Mutex::new(OutputState {
            parameter_sets: Parameters::for_codec(settings.codec),
            sent: VecDeque::with_capacity(MOST_IN_FLIGHT),
            times: EncodeTimes::default(),
        }),
        failed: Mutex::new(None),
        dropped: AtomicU32::new(0),
    });
    let mut error = [0 as c_char; 256];
    // SAFETY: `config` outlives the call, `error` is as long as it is said to
    // be, and `output` stays where it is, boxed, until after the encoder is
    // closed (`Drop`).
    let raw = unsafe {
        ffi::rift_vt_open(
            &config,
            on_output,
            &*output as *const Output as *mut c_void,
            error.as_mut_ptr(),
            error.len(),
        )
    };
    if raw.is_null() {
        return Err(ffi::reason(&error, "VideoToolbox did not open"));
    }
    // SAFETY: `raw` is live.
    let low_latency = unsafe { ffi::rift_vt_low_latency(raw) } != 0;
    Ok((
        VtSession {
            raw,
            output,
            settings: *settings,
            repeatable: false,
            last_timestamp: None,
        },
        format!(
            "VideoToolbox{}",
            if low_latency { " (low latency)" } else { "" }
        ),
    ))
}

impl VtSession {
    /// The timestamp to give the session for a picture stamped `timestamp_us`.
    fn stamp(&mut self, timestamp_us: i64) -> i64 {
        let stamp = later_than(self.last_timestamp, timestamp_us);
        self.last_timestamp = Some(stamp);
        stamp
    }

    fn refused(&self, what: &str, code: i32) -> EncodeError {
        EncodeError::Failed(format!("VideoToolbox refused {what} ({code})"))
    }
}

impl Session for VtSession {
    fn set_bitrate(&mut self, bps: u32, buffer_bits: u32) -> Result<(), String> {
        let (limit_bytes, limit_seconds) = vt_stream::rate_limit(bps, buffer_bits);
        // SAFETY: `raw` is live until the session drops.
        let code =
            unsafe { ffi::rift_vt_set_rate(self.raw, i64::from(bps), limit_bytes, limit_seconds) };
        if code != 0 {
            return Err(format!("VideoToolbox kept its rate ({code})"));
        }
        Ok(())
    }

    fn encode(&mut self, input: &EncoderInput, keyframe: bool) -> Result<(), EncodeError> {
        if let Some(reason) = self.output.failed() {
            return Err(EncodeError::Failed(reason));
        }
        let stamp = self.stamp(input.timestamp_us());
        let went_in = Instant::now();
        self.output.note_sent(stamp, went_in);
        let code = match input {
            EncoderInput::Nv12(frame) => {
                if !frame.fits(self.settings.width, self.settings.height) {
                    return Err(EncodeError::Failed(format!(
                        "a picture of {} bytes is not {}x{}",
                        frame.data.len(),
                        self.settings.width,
                        self.settings.height
                    )));
                }
                self.repeatable = false;
                // SAFETY: `raw` is live, and the picture is as long as the
                // library reads; it is copied before the call returns.
                unsafe {
                    ffi::rift_vt_send_nv12(
                        self.raw,
                        frame.data.as_ptr(),
                        stamp,
                        i32::from(keyframe),
                    )
                }
            }
            EncoderInput::Surface(frame) => {
                // SAFETY: `raw` is live, and the picture is held past the
                // call; the library holds what it keeps itself.
                let code = unsafe {
                    ffi::rift_vt_send_surface(
                        self.raw,
                        frame.picture.raw(),
                        stamp,
                        i32::from(keyframe),
                    )
                };
                self.repeatable = code == 0;
                code
            }
        };
        if code != 0 {
            return Err(self.refused("a picture", code));
        }
        self.output.note_took(stamp, went_in.elapsed());
        Ok(())
    }

    fn repeat(&mut self, timestamp_us: i64, keyframe: bool) -> Result<bool, String> {
        if let Some(reason) = self.output.failed() {
            return Err(reason);
        }
        if !self.repeatable {
            return Ok(false);
        }
        let stamp = self.stamp(timestamp_us);
        let went_in = Instant::now();
        self.output.note_sent(stamp, went_in);
        // SAFETY: `raw` is live; the picture repeated is the library's own.
        let code = unsafe { ffi::rift_vt_repeat(self.raw, stamp, i32::from(keyframe)) };
        match code {
            0 => {
                self.output.note_took(stamp, went_in.elapsed());
                Ok(true)
            }
            ffi::NOTHING_KEPT => Ok(false),
            code => Err(format!("VideoToolbox refused a repeat ({code})")),
        }
    }

    fn takes_gpu_picture(&self) -> bool {
        true
    }

    fn holds_one_back(&self) -> bool {
        // Asked to hold nothing (`MaxFrameDelayCount` 0), and real time.
        false
    }

    fn budgets_by_picture(&self) -> bool {
        // `AverageBitRate` is bits a second over the pictures' timestamps,
        // which are real, so a slower picture rate already gets the whole
        // target (`VTCompressionProperties.h`).
        false
    }
}

impl Drop for VtSession {
    fn drop(&mut self) {
        // SAFETY: closed once, here, before `output` goes; no output call
        // comes after it returns.
        unsafe { ffi::rift_vt_close(self.raw) };
    }
}

/// A sink for a session opened only to see whether it opens.
struct Nowhere;

impl EncodedSink for Nowhere {
    fn deliver(&mut self, _frame: Encoded<'_>) {}

    fn keyframe_wanted(&mut self) -> KeyframeWanted {
        KeyframeWanted::No
    }

    fn bitrate_wanted(&mut self) -> Option<u64> {
        None
    }
}

/// Whether VideoToolbox opens a hardware encoder for `codec` here, in the
/// profile a share asks for. Asked once per codec per run: an Apple Silicon
/// Mac encodes both, but a virtual machine or a Mac under heavy load may not.
pub(crate) fn opens(codec: GpuCodec) -> bool {
    #[cfg(test)]
    if super::test_hooks::NO_GPU.load(Ordering::Relaxed) {
        return false;
    }
    static H264: OnceLock<bool> = OnceLock::new();
    static H265: OnceLock<bool> = OnceLock::new();
    let asked = match codec {
        GpuCodec::H264 => &H264,
        GpuCodec::H265 => &H265,
    };
    *asked.get_or_init(|| {
        let probe = EncoderSettings {
            codec,
            width: 640,
            height: 360,
            fps: 30,
            max_bitrate_bps: 1_000_000,
            start_bitrate_bps: 1_000_000,
            h264_high: super::SEND_H264_HIGH,
            gpu_capture: true,
        };
        let sink: SharedSink = Arc::new(Mutex::new(Box::new(Nowhere)));
        match open(&probe, sink) {
            Ok((session, name)) => {
                drop(session);
                log::info!("encoder: {name} encodes {codec}");
                true
            }
            Err(reason) => {
                log::info!("encoder: no {codec} from VideoToolbox: {reason}");
                false
            }
        }
    })
}
