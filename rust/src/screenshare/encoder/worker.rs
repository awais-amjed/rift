//! The thread a GPU encoder runs on: FFmpeg's, on Linux and Windows, and
//! VideoToolbox's on the Mac.
//!
//! One picture waits for the encoder, and a newer one replaces it, since a
//! picture that waited behind a newer one is only delay. WebRTC's keyframe and
//! bitrate requests are applied before each one; encoded frames go to the
//! [`EncodedSink`]. How a picture is encoded and how the rate is moved is the
//! encoder's: a [`Session`].
//!
//! A Wayland compositor sends a picture only when the screen changes, so on a
//! still screen the encoder hears nothing, while a viewer joining still needs
//! a keyframe and WebRTC still wants a frame now and then. The last picture
//! is encoded again then: at once when a keyframe is wanted, and after
//! [`REPEAT_AFTER`] of quiet otherwise. A keyframe asked for again straight away
//! waits its turn, and one a viewer asked for waits a second from the last
//! ([`Keyframes`]).
//!
//! An encoder may keep each picture until the next goes in, as NVENC is asked
//! to above 60 fps ([`Session::holds_one_back`]). While pictures keep coming
//! that is one picture of delay, but the last one before a screen goes still
//! stayed in the encoder until the repeat a second later: a keystroke, a
//! click's result, a share's first picture and a late viewer's keyframe all
//! reached viewers that late (Nov 11 2026). So that picture is sent again once,
//! [`push_after`] with nothing new, which brings it out.
//!
//! None of that happens while the rate gate is leaving out pictures that come
//! ([`GpuEncoder::note_left_out`]): the quiet is the gate's, not the screen's.
//! A repeat skips the gate but is charged to it, and below the encoder's
//! floor each keyframe cost more than a second of WebRTC's target. The repeat
//! a second later was then dropped by WebRTC's congestion window, which asked
//! for the next keyframe, and viewers got one a second of a picture the gate
//! kept from being replaced (Nov 20 2026, `CALLS.md`). A keyframe due then
//! goes with the next picture the gate lets through.
use super::frame_rate::FrameRateScale;
use super::key_pacing::Keyframes;
use super::{clamp_bitrate, EncodedSink, EncoderInput, EncoderSettings, KeyframeWanted, Nv12Frame};
use crate::screenshare::latest::{self, Putter, Taker};
use crate::screenshare::rate_gate;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::mpsc;
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

/// Frames between keyframes when nobody asks for one. WebRTC asks whenever a
/// viewer joins or loses packets, so this is only a safety net.
pub(super) const GOP_SECONDS: u32 = 60;

/// How long a still screen goes before its last picture is encoded again.
pub(super) const REPEAT_AFTER: Duration = Duration::from_secs(1);

/// How often a quiet encoder asks whether a keyframe is wanted.
pub(super) const KEYFRAME_POLL: Duration = Duration::from_millis(100);

/// How long after the last picture offered a gate that left it out still
/// counts as shut: more than the 100 ms a capture takes to offer a refused
/// still picture again, so a capture that stops offering any is not waited on.
const GATE_HOLDS_FOR: Duration = Duration::from_millis(350);

/// The sink, as the encoder thread and its session share it.
pub(super) type SharedSink = Arc<Mutex<Box<dyn EncodedSink>>>;

/// Why a picture was not encoded.
#[derive(Debug)]
pub(super) enum EncodeError {
    /// The encoder stopped working; the share moves to another codec.
    Failed(String),
    /// The GPU would not read a DMA-BUF in this format and modifier. The
    /// picture is dropped, and the capture asks the compositor for another
    /// modifier; the encoder carries on. Only Linux has DMA-BUFs.
    #[cfg_attr(not(target_os = "linux"), allow(dead_code))]
    ImportFailed { drm_format: u32, modifier: u64 },
    /// The GPU did not convert this picture this time, in a way that passes,
    /// and the one before went out in its place, so a keyframe asked for still
    /// went. The picture is tried again on the next tick unless a newer one
    /// comes first: on a still screen it is the last change, and viewers kept
    /// the one before it until the screen changed again. Only FFmpeg's
    /// library says so.
    #[cfg_attr(target_os = "macos", allow(dead_code))]
    Instead,
}

/// One open encoder, as the thread drives it.
pub(super) trait Session {
    /// Move the average rate, and how far ahead of WebRTC's target an
    /// encoder that keeps a buffer of its own may spend, in bits
    /// ([`rate_gate::encoder_buffer_bits`]); an error leaves the old ones.
    fn set_bitrate(&mut self, bps: u32, buffer_bits: u32) -> Result<(), String>;
    /// Encode a picture. What comes out goes to the sink, now or from the
    /// encoder's own thread.
    fn encode(&mut self, input: &EncoderInput, keyframe: bool) -> Result<(), EncodeError>;
    /// Encode the last picture again, for a still screen: true if it did,
    /// false with none it can repeat (one from memory is not kept). An error
    /// ends the share's use of the encoder.
    fn repeat(&mut self, timestamp_us: i64, keyframe: bool) -> Result<bool, String>;
    /// Whether it takes a picture on the GPU, [`EncoderInput::DmaBuf`],
    /// [`EncoderInput::Wgc`] or [`EncoderInput::Surface`]; one that does not
    /// fails on it.
    fn takes_gpu_picture(&self) -> bool;
    /// Whether each picture stays in the encoder until the next goes in.
    fn holds_one_back(&self) -> bool;
    /// Whether it counts its budget in pictures, so that pictures coming
    /// slower than the rate it was opened at each get only their share of
    /// the target ([`FrameRateScale`]). FFmpeg's GPU encoders do; VideoToolbox
    /// budgets by the pictures' timestamps, and scaled it would spend up to
    /// three times WebRTC's target.
    fn budgets_by_picture(&self) -> bool;
    /// A picture the encoder dropped after `encode` took it, if one was since
    /// the last ask: whether one of them was to be a keyframe. Only an
    /// encoder that answers on its own thread (VideoToolbox) drops one
    /// unseen; FFmpeg's say so from `encode`.
    fn dropped(&mut self) -> Option<bool> {
        None
    }
}

/// How long a picture may stay in an encoder that holds one back before it is
/// sent again to bring it out: two pictures' time at the share's rate.
/// Pictures that come slower than half that rate are each followed by one
/// repeat, which brings them out sooner, at the cost of a nearly empty frame.
pub(super) fn push_after(fps: u32) -> Duration {
    Duration::from_secs_f64(2.0 / f64::from(fps.max(1)))
}

/// What a [`GpuEncoder`] is told of a DMA-BUF the GPU would not read: its
/// format and modifier.
type ImportFailed = Box<dyn Fn(u32, u64) + Send + Sync>;

/// A running GPU encoder.
pub(crate) struct GpuEncoder {
    frames: Option<Putter<EncoderInput>>,
    /// Picture buffers coming back from the encoder thread, to be filled again
    /// rather than allocated a frame at a time.
    spare: Arc<Mutex<Vec<Vec<u8>>>>,
    failed: Arc<AtomicBool>,
    /// The rate WebRTC asks for, for the rate gate and for an encoder
    /// opened to take over. The encoder itself may be at more
    /// ([`FrameRateScale`]).
    bitrate: Arc<AtomicU32>,
    /// Pictures offered to the share's feed, before the rate gate.
    offered: Arc<AtomicU32>,
    /// Whether the rate gate left out the last picture offered.
    left_out: Arc<AtomicBool>,
    // Read by the Wayland capture, which only Linux has.
    #[cfg_attr(not(target_os = "linux"), allow(dead_code))]
    import_failed: Arc<Mutex<Option<ImportFailed>>>,
    // Asked by Linux's and Windows' captures: VideoToolbox always takes one.
    #[cfg_attr(target_os = "macos", allow(dead_code))]
    takes_gpu_picture: bool,
    /// Pictures a newer one replaced while they waited for the encoder,
    /// since the feed last asked: the encoder falling behind, for the log.
    replaced: AtomicU32,
    handle: Option<JoinHandle<()>>,
    pub name: String,
}

impl GpuEncoder {
    /// Start an encoder thread, open the session on it with `open`, and wait
    /// until it has opened. `open` gives the session and the encoder's name,
    /// or why it would not open.
    pub(super) fn start<S, F>(
        settings: EncoderSettings,
        sink: Box<dyn EncodedSink>,
        open: F,
    ) -> Result<GpuEncoder, String>
    where
        S: Session + 'static,
        F: FnOnce(&EncoderSettings, SharedSink) -> Result<(S, String), String> + Send + 'static,
    {
        #[cfg(test)]
        if super::test_hooks::NO_GPU.load(Ordering::Relaxed) {
            return Err("a test took the GPU away".to_string());
        }
        let (frames_tx, frames_rx) = latest::channel();
        let (opened_tx, opened_rx) = mpsc::channel();
        let spare = Arc::new(Mutex::new(Vec::new()));
        let failed = Arc::new(AtomicBool::new(false));
        let bitrate = Arc::new(AtomicU32::new(
            settings.start_bitrate_bps.min(settings.max_bitrate_bps),
        ));
        let offered = Arc::new(AtomicU32::new(0));
        let left_out = Arc::new(AtomicBool::new(false));
        let import_failed = Arc::new(Mutex::new(None));
        let shared = Shared {
            spare: spare.clone(),
            failed: failed.clone(),
            bitrate: bitrate.clone(),
            offered: offered.clone(),
            left_out: left_out.clone(),
            import_failed: import_failed.clone(),
        };
        let handle = thread::Builder::new()
            .name("gpu-encoder".to_string())
            .spawn(move || {
                crate::screenshare::priority::raise_this_thread();
                run(settings, sink, open, frames_rx, opened_tx, shared)
            })
            .map_err(|e| format!("no encoder thread: {e}"))?;
        match opened_rx.recv() {
            Ok(Ok((name, takes_gpu_picture))) => Ok(GpuEncoder {
                frames: Some(frames_tx),
                spare,
                failed,
                bitrate,
                offered,
                left_out,
                import_failed,
                takes_gpu_picture,
                replaced: AtomicU32::new(0),
                handle: Some(handle),
                name,
            }),
            Ok(Err(reason)) => {
                let _ = handle.join();
                Err(reason)
            }
            Err(_) => {
                let _ = handle.join();
                Err("the encoder thread ended before opening".to_string())
            }
        }
    }

    /// A buffer to convert the next picture into, at least `len` bytes.
    pub(crate) fn buffer(&self, len: usize) -> Vec<u8> {
        let mut buffer = self.spare.lock().unwrap().pop().unwrap_or_default();
        buffer.resize(len, 0);
        buffer
    }

    /// Leave a picture for the encoder. One still waiting means the encoder is
    /// behind; that older one is dropped, as the capture side drops its own
    /// when conversion lags.
    pub(crate) fn submit(&self, frame: Nv12Frame) {
        self.submit_input(EncoderInput::Nv12(frame));
    }

    /// [`submit`](Self::submit), for a picture in memory or on the GPU. A
    /// DMA-BUF dropped here goes back to PipeWire.
    pub(crate) fn submit_input(&self, input: EncoderInput) {
        if let Some(frames) = &self.frames {
            if let Some(dropped) = frames.put(input) {
                self.replaced.fetch_add(1, Ordering::Relaxed);
                recycle(&self.spare, dropped);
            }
        }
    }

    /// Whether the encoder takes a picture on the GPU: VAAPI's does, and NVENC's
    /// where its GL side opened on Linux or its D3D11 side on Windows.
    #[cfg_attr(target_os = "macos", allow(dead_code))]
    pub(crate) fn takes_gpu_picture(&self) -> bool {
        self.takes_gpu_picture
    }

    /// What to call, from the encoder's thread, with the format and modifier
    /// of a DMA-BUF the GPU would not read.
    #[cfg_attr(not(target_os = "linux"), allow(dead_code))]
    pub(crate) fn on_import_failed(&self, told: ImportFailed) {
        *self.import_failed.lock().unwrap() = Some(told);
    }

    /// Whether the encoder has stopped working. The share then has to move to
    /// another codec; this one will not recover.
    pub(crate) fn failed(&self) -> bool {
        self.failed.load(Ordering::Relaxed)
    }

    /// The rate WebRTC last asked for, inside the cap. Not raised to the
    /// encoder's floor ([`clamp_bitrate`]): the rate gate holds the share to
    /// this, so a link under the floor gets fewer pictures, not more bits.
    pub(crate) fn bitrate(&self) -> u32 {
        self.bitrate.load(Ordering::Relaxed)
    }

    pub(crate) fn name(&self) -> &str {
        &self.name
    }

    /// Count a picture offered to the share's feed, whether or not the rate
    /// gate then lets it through: what the encoder's rate is scaled to.
    pub(crate) fn note_offered(&self) {
        self.offered.fetch_add(1, Ordering::Relaxed);
    }

    /// Say whether the rate gate left out the picture just offered: while it
    /// does, a still screen's repeats wait.
    pub(crate) fn note_left_out(&self, left_out: bool) {
        self.left_out.store(left_out, Ordering::Relaxed);
    }

    /// The pictures replaced before the encoder took them since the last
    /// call, counted again from none.
    pub(crate) fn take_replaced(&self) -> u32 {
        self.replaced.swap(0, Ordering::Relaxed)
    }
}

impl Drop for GpuEncoder {
    fn drop(&mut self) {
        // Closing the mailbox is the stop signal.
        self.frames.take();
        if let Some(handle) = self.handle.take() {
            if handle.join().is_err() {
                log::warn!("encoder: thread panicked");
            }
        }
    }
}

/// What the encoder thread shares with the [`GpuEncoder`] that owns it.
struct Shared {
    spare: Arc<Mutex<Vec<Vec<u8>>>>,
    failed: Arc<AtomicBool>,
    /// What WebRTC last asked for, inside the cap but not raised to the
    /// encoder's floor: what the rate gate holds the share to.
    bitrate: Arc<AtomicU32>,
    offered: Arc<AtomicU32>,
    left_out: Arc<AtomicBool>,
    import_failed: Arc<Mutex<Option<ImportFailed>>>,
}

/// A picture done with: its buffer kept for the next, or its DMA-BUF given
/// back.
fn recycle(spare: &Mutex<Vec<Vec<u8>>>, input: EncoderInput) {
    match input {
        EncoderInput::Nv12(frame) => spare.lock().unwrap().push(frame.data),
        #[cfg(target_os = "linux")]
        EncoderInput::DmaBuf(frame) => drop(frame),
        #[cfg(target_os = "windows")]
        EncoderInput::Wgc(frame) => drop(frame),
        #[cfg(target_os = "macos")]
        EncoderInput::Surface(frame) => drop(frame),
    }
}

/// The rate an encoder opens at.
pub(super) fn start_bitrate(settings: &EncoderSettings) -> u32 {
    let start = clamp_bitrate(
        u64::from(settings.start_bitrate_bps),
        settings.max_bitrate_bps,
    );
    #[cfg(test)]
    let start = if super::test_hooks::IGNORE_RATE.load(Ordering::Relaxed) {
        settings.max_bitrate_bps
    } else {
        start
    };
    start
}

fn run<S, F>(
    settings: EncoderSettings,
    sink: Box<dyn EncodedSink>,
    open: F,
    frames: Taker<EncoderInput>,
    opened: mpsc::Sender<Result<(String, bool), String>>,
    shared: Shared,
) where
    S: Session,
    F: FnOnce(&EncoderSettings, SharedSink) -> Result<(S, String), String>,
{
    let sink: SharedSink = Arc::new(Mutex::new(sink));
    let (mut session, name) = match open(&settings, sink.clone()) {
        Ok(opened) => opened,
        Err(reason) => {
            let _ = opened.send(Err(reason));
            return;
        }
    };
    #[cfg(test)]
    {
        use super::test_hooks::{MOST_OPEN, OPEN};
        MOST_OPEN.fetch_max(OPEN.fetch_add(1, Ordering::SeqCst) + 1, Ordering::SeqCst);
    }
    let _ = opened.send(Ok((name.clone(), session.takes_gpu_picture())));

    // WebRTC's target raised to the floor, and the rate and buffer the
    // encoder is at: that scaled to the pictures that come, and the gate's
    // allowance of it.
    let mut target = clamp_bitrate(
        u64::from(settings.start_bitrate_bps),
        settings.max_bitrate_bps,
    );
    let mut current = (target, rate_gate::encoder_buffer_bits(target));
    let mut scale = FrameRateScale::new(settings.fps);
    let by_picture = session.budgets_by_picture();
    // The first picture, and any a viewer asks for, must be one it can start
    // from; a request that arrives while a picture is being dropped waits for
    // the next.
    let mut keys = Keyframes::new();
    // The last picture encoded, its timestamp and when: what a still screen
    // repeats, and how long it has been still.
    let mut last: Option<(i64, Instant)> = None;
    // That picture, when it came from memory: the session keeps a DMA-BUF's
    // to repeat itself, but not one of these, and a still Wayland screen
    // sends nothing more.
    let mut kept: Option<Nv12Frame> = None;
    // Since when the session holds back a picture viewers have yet to see: a
    // new one, or a keyframe. A repeat sent only to mark time is not one.
    let holds = session.holds_one_back();
    let push_after = push_after(settings.fps);
    let mut held: Option<Instant> = None;
    // A picture that went out as the one before it ([`EncodeError::Instead`]).
    let mut again: Option<EncoderInput> = None;
    // A picture the encoder dropped after taking it ([`Session::dropped`]):
    // a still screen repeats at once rather than in a second.
    let mut owed = false;
    // The pictures offered so far, and when that last went up: a gate that
    // left out the last picture holds the screen only while they still come.
    let mut offered_seen = (shared.offered.load(Ordering::Relaxed), Instant::now());
    #[cfg(test)]
    let mut fed = 0u32;
    loop {
        // VideoToolbox and CoreVideo are called for every picture.
        #[cfg(target_os = "macos")]
        let _pool = crate::autorelease::pool();
        let wait = match held {
            Some(since) => push_after
                .saturating_sub(since.elapsed())
                .clamp(Duration::from_millis(1), KEYFRAME_POLL),
            None => KEYFRAME_POLL,
        };
        let mut input = frames.take_timeout(wait);
        if input.is_none() && frames.closed() {
            break;
        }
        match (&input, again.take()) {
            (Some(_), Some(older)) => recycle(&shared.spare, older),
            // Under a time after the picture that went out in its place.
            (None, Some(mut older)) => {
                if let Some((timestamp_us, at)) = last {
                    older.set_timestamp_us(timestamp_us + at.elapsed().as_micros() as i64);
                }
                input = Some(older);
            }
            _ => {}
        }
        if shared.failed.load(Ordering::Relaxed) {
            break;
        }
        #[cfg(test)]
        if input.is_some() {
            let fail_after = super::test_hooks::FAIL_AFTER.load(Ordering::Relaxed);
            if fail_after > 0 && fed >= fail_after {
                log::warn!("encoder: {name} stopped working: a test made it fail");
                shared.failed.store(true, Ordering::Relaxed);
                break;
            }
            fed += 1;
        }
        let (wanted_key, wanted_rate) = {
            let mut sink = sink.lock().unwrap();
            (sink.keyframe_wanted(), sink.bitrate_wanted())
        };
        keys.heard(wanted_key);
        if let Some(keyframe) = session.dropped() {
            if keyframe {
                keys.heard(KeyframeWanted::Mend);
            }
            owed = true;
        }
        if let Some(requested) = wanted_rate {
            target = clamp_bitrate(requested, settings.max_bitrate_bps);
            let asked = requested.min(u64::from(settings.max_bitrate_bps)) as u32;
            shared.bitrate.store(asked, Ordering::Relaxed);
            #[cfg(test)]
            super::test_hooks::LAST_RATE.store(target, Ordering::Relaxed);
        }
        let offered = shared.offered.load(Ordering::Relaxed);
        if offered != offered_seen.0 {
            offered_seen = (offered, Instant::now());
        }
        let gate_shut =
            shared.left_out.load(Ordering::Relaxed) && offered_seen.1.elapsed() < GATE_HOLDS_FOR;
        let before = scale.scale();
        scale.observe(offered, Instant::now());
        if by_picture && scale.scale() != before {
            log::info!(
                "encoder: {name}: {:.0} of {} pictures a second come, so each gets {:.2}x the \
                 rate's share",
                f64::from(settings.fps) / scale.scale(),
                settings.fps,
                scale.scale(),
            );
        }
        let each = if by_picture { scale.rate(target) } else { target };
        let rate = (each, rate_gate::encoder_buffer_bits(target));
        #[cfg(test)]
        if super::test_hooks::IGNORE_RATE.load(Ordering::Relaxed) {
            // Heard, so the rest of the share knows the target, but not
            // passed on.
            current = rate;
        }
        if rate != current {
            match session.set_bitrate(rate.0, rate.1) {
                Ok(()) => current = rate,
                Err(e) => log::warn!("encoder: moving the bitrate to {}: {e}", rate.0),
            }
        }

        // A keyframe waiting its turn still moves things on: a still screen repeats
        // its picture rather than wait for one that may never come.
        let key_now = keys.next(Instant::now());

        let Some(input) = input else {
            // A still screen.
            let Some((timestamp_us, at)) = last else {
                continue;
            };
            if gate_shut {
                continue;
            }
            let still = at.elapsed();
            let push = held.is_some_and(|since| since.elapsed() >= push_after);
            if !keys.due(Instant::now()) && !push && !owed && still < REPEAT_AFTER {
                continue;
            }
            owed = false;
            let timestamp_us = timestamp_us + still.as_micros() as i64;
            #[cfg(test)]
            if super::test_hooks::FAIL_REPEAT.load(Ordering::Relaxed) {
                log::warn!("encoder: {name} stopped working: a test failed its repeat");
                shared.failed.store(true, Ordering::Relaxed);
                break;
            }
            match session.repeat(timestamp_us, key_now) {
                Ok(true) => {
                    keys.encoded(key_now, Instant::now());
                    last = Some((timestamp_us, Instant::now()));
                    held = (holds && key_now).then(Instant::now);
                }
                // The session keeps no picture from memory: this thread does.
                Ok(false) if kept.is_some() => {
                    let mut frame = kept.take().unwrap();
                    frame.timestamp_us = timestamp_us;
                    let input = EncoderInput::Nv12(frame);
                    let result = session.encode(&input, key_now);
                    kept = match input {
                        EncoderInput::Nv12(frame) => Some(frame),
                        #[cfg(target_os = "linux")]
                        EncoderInput::DmaBuf(_) => None,
                        #[cfg(target_os = "windows")]
                        EncoderInput::Wgc(_) => None,
                        #[cfg(target_os = "macos")]
                        EncoderInput::Surface(_) => None,
                    };
                    match result {
                        // Only a picture on the GPU goes out as another.
                        Ok(()) | Err(EncodeError::Instead) => {
                            keys.encoded(key_now, Instant::now());
                            last = Some((timestamp_us, Instant::now()));
                            held = (holds && key_now).then(Instant::now);
                        }
                        Err(EncodeError::Failed(e)) => {
                            log::warn!("encoder: {name} stopped working: {e}");
                            shared.failed.store(true, Ordering::Relaxed);
                            break;
                        }
                        // Only a DMA-BUF is imported.
                        Err(EncodeError::ImportFailed { .. }) => held = None,
                    }
                }
                // Nothing kept to repeat: the next picture is the keyframe.
                Ok(false) => {
                    last = None;
                    held = None;
                }
                Err(e) => {
                    log::warn!("encoder: {name} stopped working: {e}");
                    shared.failed.store(true, Ordering::Relaxed);
                    break;
                }
            }
            continue;
        };
        let timestamp_us = input.timestamp_us();
        owed = false;
        let result = session.encode(&input, key_now);
        match input {
            EncoderInput::Nv12(frame) if result.is_ok() => {
                if let Some(older) = kept.replace(frame) {
                    recycle(&shared.spare, EncoderInput::Nv12(older));
                }
            }
            input if matches!(result, Err(EncodeError::Instead)) => again = Some(input),
            input => {
                // A DMA-BUF encoded is the session's to repeat now.
                if result.is_ok() {
                    if let Some(older) = kept.take() {
                        recycle(&shared.spare, EncoderInput::Nv12(older));
                    }
                }
                recycle(&shared.spare, input);
            }
        }
        match result {
            Ok(()) | Err(EncodeError::Instead) => {
                keys.encoded(key_now, Instant::now());
                last = Some((timestamp_us, Instant::now()));
                held = holds.then(Instant::now);
            }
            Err(EncodeError::ImportFailed {
                drm_format,
                modifier,
            }) => {
                log::info!(
                    "encoder: {name} cannot read format {drm_format:#x} with modifier \
                     {modifier:#x}; the picture is dropped"
                );
                if let Some(told) = &*shared.import_failed.lock().unwrap() {
                    told(drm_format, modifier);
                }
            }
            Err(EncodeError::Failed(e)) => {
                log::warn!("encoder: {name} stopped working: {e}");
                shared.failed.store(true, Ordering::Relaxed);
                break;
            }
        }
    }
    // Dropping it closes the encoder; a picture it still holds back is not
    // sent.
    drop(session);
    #[cfg(test)]
    super::test_hooks::OPEN.fetch_sub(1, Ordering::SeqCst);
    log::info!("encoder: {name} closed");
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::screenshare::encoder::{Encoded, GpuCodec, KeyframeWanted};

    /// The keyframe the sink says WebRTC wants, taken once.
    type Wanted = Arc<Mutex<KeyframeWanted>>;

    fn want(wanted: &Wanted, kind: KeyframeWanted) {
        *wanted.lock().unwrap() = kind;
    }
    use std::time::{Duration, Instant};

    /// What the fake encoder was asked to do.
    #[derive(Default)]
    struct Asked {
        pictures: u32,
        /// Each repeat, and whether it was a keyframe.
        repeats: Vec<bool>,
        /// Each rate it was moved to.
        rates: Vec<u32>,
        /// Each picture's timestamp, as it was asked to encode it.
        stamps: Vec<i64>,
        /// Whether each picture encoded was asked to be a keyframe.
        keys: Vec<bool>,
        /// A picture the encoder drops unseen, as VideoToolbox can: whether
        /// it was to be a keyframe.
        drop: Option<bool>,
    }

    struct FakeSession {
        asked: Arc<Mutex<Asked>>,
        /// Every picture fails to import, with this format and modifier.
        import_fails: Option<(u32, u64)>,
        /// Whether it keeps a picture to repeat, as VAAPI keeps a DMA-BUF's;
        /// a picture from memory it does not.
        repeats_itself: bool,
        /// Whether it says it holds each picture until the next goes in.
        holds: bool,
        /// The encode, counted from 0, that sends the picture before instead.
        instead_at: Option<usize>,
        /// Whether it counts its budget in pictures, as FFmpeg's do.
        by_picture: bool,
    }

    impl Session for FakeSession {
        fn set_bitrate(&mut self, bps: u32, _buffer_bits: u32) -> Result<(), String> {
            self.asked.lock().unwrap().rates.push(bps);
            Ok(())
        }

        fn encode(&mut self, input: &EncoderInput, keyframe: bool) -> Result<(), EncodeError> {
            if let Some((drm_format, modifier)) = self.import_fails {
                return Err(EncodeError::ImportFailed {
                    drm_format,
                    modifier,
                });
            }
            let mut asked = self.asked.lock().unwrap();
            asked.stamps.push(input.timestamp_us());
            if self.instead_at == Some(asked.stamps.len() - 1) {
                return Err(EncodeError::Instead);
            }
            asked.pictures += 1;
            asked.keys.push(keyframe);
            Ok(())
        }

        fn repeat(&mut self, _timestamp_us: i64, keyframe: bool) -> Result<bool, String> {
            if !self.repeats_itself {
                return Ok(false);
            }
            self.asked.lock().unwrap().repeats.push(keyframe);
            Ok(true)
        }

        fn takes_gpu_picture(&self) -> bool {
            true
        }

        fn holds_one_back(&self) -> bool {
            self.holds
        }

        fn budgets_by_picture(&self) -> bool {
            self.by_picture
        }

        fn dropped(&mut self) -> Option<bool> {
            self.asked.lock().unwrap().drop.take()
        }
    }

    struct FakeSink {
        keyframe: Wanted,
        /// A rate WebRTC asks for, once.
        rate: Arc<Mutex<Option<u64>>>,
    }

    impl EncodedSink for FakeSink {
        fn deliver(&mut self, _frame: Encoded<'_>) {}

        fn keyframe_wanted(&mut self) -> KeyframeWanted {
            std::mem::replace(&mut *self.keyframe.lock().unwrap(), KeyframeWanted::No)
        }

        fn bitrate_wanted(&mut self) -> Option<u64> {
            self.rate.lock().unwrap().take()
        }
    }

    const SETTINGS: EncoderSettings = EncoderSettings {
        codec: GpuCodec::H264,
        width: 64,
        height: 64,
        fps: 30,
        max_bitrate_bps: 1_000_000,
        start_bitrate_bps: 1_000_000,
        h264_high: false,
        gpu_capture: false,
    };

    /// A fake encoder, what it is asked, and the sink's keyframe request.
    fn fake(import_fails: Option<(u32, u64)>) -> (GpuEncoder, Arc<Mutex<Asked>>, Wanted) {
        fake_session(import_fails, true, false)
    }

    fn fake_session(
        import_fails: Option<(u32, u64)>,
        repeats_itself: bool,
        holds: bool,
    ) -> (GpuEncoder, Arc<Mutex<Asked>>, Wanted) {
        let (encoder, asked, keyframe, _) =
            fake_with_rate(import_fails, repeats_itself, holds, None);
        (encoder, asked, keyframe)
    }

    type Fake = (
        GpuEncoder,
        Arc<Mutex<Asked>>,
        Wanted,
        Arc<Mutex<Option<u64>>>,
    );

    fn fake_with_rate(
        import_fails: Option<(u32, u64)>,
        repeats_itself: bool,
        holds: bool,
        rate: Option<u64>,
    ) -> Fake {
        fake_budgeting(import_fails, repeats_itself, holds, rate, true)
    }

    fn fake_budgeting(
        import_fails: Option<(u32, u64)>,
        repeats_itself: bool,
        holds: bool,
        rate: Option<u64>,
        by_picture: bool,
    ) -> Fake {
        let asked = Arc::new(Mutex::new(Asked::default()));
        let keyframe = Arc::new(Mutex::new(KeyframeWanted::No));
        let session = FakeSession {
            asked: asked.clone(),
            import_fails,
            repeats_itself,
            holds,
            instead_at: None,
            by_picture,
        };
        let rate = Arc::new(Mutex::new(rate));
        let encoder = GpuEncoder::start(
            SETTINGS,
            Box::new(FakeSink {
                keyframe: keyframe.clone(),
                rate: rate.clone(),
            }),
            move |_: &EncoderSettings, _: SharedSink| Ok((session, "fake".to_string())),
        )
        .unwrap();
        (encoder, asked, keyframe, rate)
    }

    #[test]
    fn half_the_pictures_get_twice_the_rate_each() {
        // Opened for 30 a second, fed 15, WebRTC asking for half the cap.
        let (encoder, asked, _, _) = fake_with_rate(None, true, false, Some(500_000));
        let start = Instant::now();
        while start.elapsed() < Duration::from_millis(2500) {
            encoder.note_offered();
            encoder.submit_input(picture());
            thread::sleep(Duration::from_millis(1000 / 15));
        }
        let rates = asked.lock().unwrap().rates.clone();
        assert_eq!(rates.first(), Some(&500_000), "{rates:?}");
        let last = *rates.last().unwrap();
        assert!((900_000..=1_100_000).contains(&last), "{rates:?}");
        // The gate still holds the encoder to what WebRTC asked for.
        assert_eq!(encoder.bitrate(), 500_000);
    }

    #[test]
    fn an_encoder_that_budgets_by_time_is_left_at_webrtcs_rate() {
        // VideoToolbox, fed half the pictures it was opened for: it already
        // spends its average a second, so scaled it would send twice the target.
        let (encoder, asked, _, _) = fake_budgeting(None, true, false, Some(500_000), false);
        let start = Instant::now();
        while start.elapsed() < Duration::from_millis(2500) {
            encoder.note_offered();
            encoder.submit_input(picture());
            thread::sleep(Duration::from_millis(1000 / 15));
        }
        assert_eq!(asked.lock().unwrap().rates, vec![500_000]);
    }

    #[test]
    fn a_full_rate_is_left_as_webrtc_asks() {
        let (encoder, asked, _, _) = fake_with_rate(None, true, false, Some(500_000));
        let start = Instant::now();
        while start.elapsed() < Duration::from_millis(2500) {
            encoder.note_offered();
            encoder.submit_input(picture());
            thread::sleep(Duration::from_millis(1000 / 30));
        }
        assert_eq!(asked.lock().unwrap().rates, vec![500_000]);
    }

    #[test]
    fn under_the_floor_the_encoder_keeps_it_and_the_gate_holds_to_webrtc() {
        // A link WebRTC puts at 30 kbps: each picture still gets the floor's
        // share, and the gate lets fewer of them through, so what goes out is
        // what WebRTC asked for (a share held to the floor sent five times
        // that, Nov 20 2026).
        let (encoder, asked, _, _) = fake_with_rate(None, true, false, Some(30_000));
        let start = Instant::now();
        while start.elapsed() < Duration::from_millis(500) {
            encoder.note_offered();
            encoder.submit_input(picture());
            thread::sleep(Duration::from_millis(1000 / 30));
        }
        assert_eq!(
            asked.lock().unwrap().rates,
            vec![super::super::MIN_BITRATE_BPS]
        );
        assert_eq!(encoder.bitrate(), 30_000);
    }

    /// A fake encoder whose second picture goes out as the first.
    fn fake_instead() -> (GpuEncoder, Arc<Mutex<Asked>>) {
        let asked = Arc::new(Mutex::new(Asked::default()));
        let session = FakeSession {
            asked: asked.clone(),
            import_fails: None,
            repeats_itself: true,
            holds: false,
            instead_at: Some(1),
            by_picture: true,
        };
        let encoder = GpuEncoder::start(
            SETTINGS,
            Box::new(FakeSink {
                keyframe: Arc::new(Mutex::new(KeyframeWanted::No)),
                rate: Arc::new(Mutex::new(None)),
            }),
            move |_: &EncoderSettings, _: SharedSink| Ok((session, "fake".to_string())),
        )
        .unwrap();
        (encoder, asked)
    }

    fn picture_at(timestamp_us: i64) -> EncoderInput {
        EncoderInput::Nv12(Nv12Frame {
            data: vec![0; Nv12Frame::len_for(64, 64)],
            timestamp_us,
        })
    }

    #[test]
    fn a_picture_sent_as_the_one_before_is_tried_again_on_a_still_screen() {
        let (encoder, asked) = fake_instead();
        let encoded = || asked.lock().unwrap().stamps.len();
        encoder.submit_input(picture_at(1_000));
        assert!(until(Duration::from_secs(1), || encoded() == 1));
        encoder.submit_input(picture_at(2_000));
        // Nothing newer comes: the second is encoded again, a tick later and
        // under a later time, well before a still screen's repeat.
        assert!(until(Duration::from_millis(500), || encoded() == 3));
        let asked = asked.lock().unwrap();
        assert_eq!(asked.pictures, 2);
        assert_eq!(&asked.stamps[..2], &[1_000, 2_000]);
        assert!(asked.stamps[2] > 2_000, "{:?}", asked.stamps);
        assert!(asked.repeats.is_empty(), "repeated {:?}", asked.repeats);
        assert!(!encoder.failed());
    }

    #[test]
    fn a_newer_picture_takes_the_place_of_one_to_try_again() {
        let (encoder, asked) = fake_instead();
        let encoded = || asked.lock().unwrap().stamps.len();
        encoder.submit_input(picture_at(1_000));
        assert!(until(Duration::from_secs(1), || encoded() == 1));
        encoder.submit_input(picture_at(2_000));
        assert!(until(Duration::from_secs(1), || encoded() == 2));
        // Likely within the tick before the second is tried again; a busy
        // machine may try it once first.
        encoder.submit_input(picture_at(3_000));
        assert!(until(Duration::from_secs(1), || {
            asked.lock().unwrap().stamps.contains(&3_000)
        }));
        thread::sleep(Duration::from_millis(300));
        let stamps = asked.lock().unwrap().stamps.clone();
        assert_eq!(&stamps[..2], &[1_000, 2_000]);
        assert_eq!(stamps.last(), Some(&3_000), "{stamps:?}");
        assert!(stamps.len() <= 4, "{stamps:?}");
    }

    fn picture() -> EncoderInput {
        EncoderInput::Nv12(Nv12Frame {
            data: vec![0; Nv12Frame::len_for(64, 64)],
            timestamp_us: 1,
        })
    }

    /// Waits up to `within` for `done` to hold.
    fn until(within: Duration, mut done: impl FnMut() -> bool) -> bool {
        let start = Instant::now();
        while start.elapsed() < within {
            if done() {
                return true;
            }
            thread::sleep(Duration::from_millis(5));
        }
        done()
    }

    #[test]
    fn a_still_screen_is_repeated_each_second() {
        let (encoder, asked, _) = fake(None);
        encoder.submit_input(picture());
        assert!(until(Duration::from_millis(200), || asked
            .lock()
            .unwrap()
            .pictures
            == 1));
        thread::sleep(Duration::from_millis(2200));
        let asked = asked.lock().unwrap();
        assert_eq!(asked.repeats, vec![false, false]);
        assert_eq!(asked.pictures, 1);
    }

    #[test]
    fn nothing_is_repeated_while_the_gate_leaves_pictures_out() {
        let (encoder, asked, keyframe) = fake(None);
        encoder.submit_input(picture());
        assert!(until(Duration::from_millis(200), || asked
            .lock()
            .unwrap()
            .pictures
            == 1));
        // The chain breaks while the gate is refusing what the capture offers
        // every 100 ms: no repeat and no keyframe of the old picture.
        want(&keyframe, KeyframeWanted::Mend);
        let start = Instant::now();
        while start.elapsed() < Duration::from_millis(1500) {
            encoder.note_offered();
            encoder.note_left_out(true);
            thread::sleep(Duration::from_millis(100));
        }
        assert!(asked.lock().unwrap().repeats.is_empty());
        // The next picture let through is the keyframe.
        encoder.note_offered();
        encoder.note_left_out(false);
        encoder.submit_input(picture());
        assert!(until(Duration::from_millis(200), || asked
            .lock()
            .unwrap()
            .keys
            == vec![true, true]));
    }

    #[test]
    fn a_gate_that_left_out_the_last_picture_does_not_hold_a_capture_gone_quiet() {
        let (encoder, asked, keyframe) = fake(None);
        encoder.submit_input(picture());
        assert!(until(Duration::from_millis(200), || asked
            .lock()
            .unwrap()
            .pictures
            == 1));
        encoder.note_offered();
        encoder.note_left_out(true);
        want(&keyframe, KeyframeWanted::Mend);
        assert!(until(Duration::from_millis(600), || {
            asked.lock().unwrap().repeats == vec![true]
        }));
    }

    #[test]
    fn a_keyframe_request_on_a_still_screen_repeats_at_once() {
        let (encoder, asked, keyframe) = fake(None);
        encoder.submit_input(picture());
        assert!(until(Duration::from_millis(200), || asked
            .lock()
            .unwrap()
            .pictures
            == 1));
        want(&keyframe, KeyframeWanted::Mend);
        assert!(until(Duration::from_millis(150), || {
            asked.lock().unwrap().repeats == vec![true]
        }));
    }

    #[test]
    fn a_picture_the_encoder_dropped_is_repeated_at_once() {
        let (encoder, asked, _) = fake(None);
        encoder.submit_input(picture());
        assert!(until(Duration::from_millis(200), || asked
            .lock()
            .unwrap()
            .pictures
            == 1));
        asked.lock().unwrap().drop = Some(false);
        assert!(until(Duration::from_millis(300), || {
            asked.lock().unwrap().repeats == vec![false]
        }));
    }

    #[test]
    fn a_keyframe_the_encoder_dropped_is_asked_for_again() {
        let (encoder, asked, _) = fake(None);
        encoder.submit_input(picture());
        assert!(until(Duration::from_millis(200), || asked
            .lock()
            .unwrap()
            .pictures
            == 1));
        // Its first picture was the keyframe, dropped: the repeat is one too.
        asked.lock().unwrap().drop = Some(true);
        assert!(until(Duration::from_millis(300), || {
            asked.lock().unwrap().repeats == vec![true]
        }));
    }

    #[test]
    fn a_viewers_keyframe_on_a_still_screen_waits_a_second_from_the_last() {
        let (encoder, asked, keyframe) = fake(None);
        encoder.submit_input(picture());
        assert!(until(Duration::from_millis(200), || asked
            .lock()
            .unwrap()
            .pictures
            == 1));
        // The first picture was a keyframe, just now.
        want(&keyframe, KeyframeWanted::Viewer);
        thread::sleep(Duration::from_millis(600));
        assert!(asked.lock().unwrap().repeats.is_empty());
        assert!(until(Duration::from_millis(700), || {
            asked.lock().unwrap().repeats == vec![true]
        }));
    }

    #[test]
    fn a_still_picture_from_memory_is_encoded_again() {
        // NVENC takes every picture from memory and keeps none to repeat, and
        // a GNOME screen that is still sends nothing more.
        let (encoder, asked, keyframe) = fake_session(None, false, false);
        encoder.submit_input(picture());
        assert!(until(Duration::from_millis(200), || asked
            .lock()
            .unwrap()
            .pictures
            == 1));
        // A keyframe wanted at once gets the picture at once.
        want(&keyframe, KeyframeWanted::Mend);
        assert!(until(Duration::from_millis(150), || asked
            .lock()
            .unwrap()
            .pictures
            == 2));
        // And once a second while nothing new comes.
        thread::sleep(Duration::from_millis(1200));
        assert_eq!(asked.lock().unwrap().pictures, 3);
        assert!(!encoder.failed());
    }

    #[test]
    fn a_picture_held_back_is_sent_again_once_to_bring_it_out() {
        // NVENC above 60 fps hands a picture out when the next goes in, and
        // on a still screen none does.
        let (encoder, asked, keyframe) = fake_session(None, true, true);
        encoder.submit_input(picture());
        assert!(until(Duration::from_millis(200), || asked
            .lock()
            .unwrap()
            .pictures
            == 1));
        // Two pictures' time later (67 ms at 30 fps), not the second a still
        // screen otherwise waits.
        assert!(until(Duration::from_millis(250), || {
            asked.lock().unwrap().repeats == vec![false]
        }));
        // Once: the repeat itself is nothing a viewer waits for.
        thread::sleep(Duration::from_millis(400));
        assert_eq!(asked.lock().unwrap().repeats, vec![false]);
        // A keyframe is held back too, and brought out.
        want(&keyframe, KeyframeWanted::Mend);
        assert!(until(Duration::from_millis(400), || {
            asked.lock().unwrap().repeats == vec![false, true, false]
        }));
        thread::sleep(Duration::from_millis(300));
        assert_eq!(asked.lock().unwrap().repeats, vec![false, true, false]);
    }

    #[test]
    fn a_held_picture_from_memory_is_encoded_again_to_bring_it_out() {
        // NVENC taking pictures from memory keeps none to repeat: the thread
        // sends its own copy again.
        let (encoder, asked, _) = fake_session(None, false, true);
        encoder.submit_input(picture());
        assert!(until(Duration::from_millis(350), || asked
            .lock()
            .unwrap()
            .pictures
            == 2));
        thread::sleep(Duration::from_millis(400));
        assert_eq!(asked.lock().unwrap().pictures, 2);
    }

    #[test]
    fn pictures_that_keep_coming_are_not_sent_again() {
        let (encoder, asked, _) = fake_session(None, true, true);
        // 30 a second for half a second: each brings the one before it out.
        for _ in 0..15 {
            encoder.submit_input(picture());
            thread::sleep(Duration::from_millis(33));
        }
        assert!(asked.lock().unwrap().repeats.len() <= 1);
    }

    #[test]
    fn the_push_waits_two_pictures() {
        assert_eq!(push_after(120), Duration::from_secs_f64(2.0 / 120.0));
        assert_eq!(push_after(0), Duration::from_secs(2));
    }

    #[test]
    fn an_import_failure_drops_the_picture_and_keeps_the_encoder() {
        let (encoder, asked, _) = fake(Some((0x3432_5258, 0x0100_0000_0000_0002)));
        let (told_tx, told_rx) = mpsc::channel();
        let told_tx = Mutex::new(told_tx);
        encoder.on_import_failed(Box::new(move |drm_format, modifier| {
            let _ = told_tx.lock().unwrap().send((drm_format, modifier));
        }));
        encoder.submit_input(picture());
        let told = told_rx.recv_timeout(Duration::from_secs(1)).unwrap();
        assert_eq!(told, (0x3432_5258, 0x0100_0000_0000_0002));
        assert!(!encoder.failed());
        // Nothing was encoded, so a still screen has nothing to repeat.
        thread::sleep(Duration::from_millis(1200));
        assert!(asked.lock().unwrap().repeats.is_empty());
        assert!(!encoder.failed());
    }
}
