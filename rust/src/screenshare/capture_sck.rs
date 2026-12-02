//! A Mac share on Rift's own ScreenCaptureKit stream
//! (`native/mac_share/sck_capture.m`): Apple's picker for what to share, then
//! each picture to VideoToolbox as ScreenCaptureKit's IOSurface, never coming
//! to the CPU (`encoder/videotoolbox.rs`). A raw feed (VP8 or VP9 after a fall
//! back, or a step down the codec ladder) reads the same pictures from memory.
//!
//! Only a share whose codec VideoToolbox makes, with GPU capture on, runs here
//! (`vt_stream::takes_rifts_stream`); everything else runs on libwebrtc's capturer,
//! which puts up Apple's picker itself. That capturer hands out no
//! `SCContentFilter` to capture with, so this stream puts the picker up on
//! its own: the seam with the share's other path is [`run`], which either
//! takes the request or hands it back. Not yet driven on a Mac.
//!
//! ScreenCaptureKit sends a picture only when what is shared changed, as a
//! Wayland compositor does, so the last one is sent again on `still.rs`'s
//! clock for a raw feed, and the GPU encoder repeats its own (`worker.rs`).
use super::capture::{shows_something, CaptureRequest, Command, Feed, Progress, VideoSlot};
use super::encoder::{self, vt_stream};
use super::frames::{now_us, Converter};
use super::gpu_feed::{GpuFeed, Picture};
use super::latest::{self, Putter, Taker};
use super::mac_share::{self as ffi, RiftSckPicked, RiftSckStream, SckPicture};
use super::pacer::{self, Pacer};
use super::pixels::ByteOrder;
use super::resolution::Size;
use super::still::{Repeats, REPEAT_EVERY};
use crate::api::screenshare::types::ScreenshareEvent;
use livekit::webrtc::desktop_capturer::DesktopCaptureSourceType;
use std::ffi::{c_char, c_void, CStr};
use std::ptr::NonNull;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::mpsc::{self, RecvTimeoutError, TryRecvError};
use std::sync::{Arc, Mutex, Weak};
use std::thread;
use std::time::{Duration, Instant};
use tokio::sync::mpsc::UnboundedSender;

/// How often the capture thread looks for a stop, an ended stream or a new
/// rate, and a picker for an answer. The pictures never wait on it.
const POLL: Duration = Duration::from_millis(100);

/// Word for word what the app takes as no failure
/// (`ScreenshareCubit.pickerClosed`), as the Wayland portal's cancel says.
const PICKER_CLOSED: &str = "The desktop's picker was closed without a choice";

/// How a share went on Rift's stream.
pub(super) enum Handoff {
    /// It ran, or the picker was closed, and is over.
    Done,
    /// Not on Rift's stream: libwebrtc's capturer takes the request.
    Fallback(CaptureRequest),
}

/// Runs the share on Rift's stream until a stop or until the stream ends.
pub(super) fn run(
    request: CaptureRequest,
    fps: &AtomicU32,
    progress: &UnboundedSender<Progress>,
    slot: &VideoSlot,
    command_rx: &mpsc::Receiver<Command>,
) -> Handoff {
    if !vt_stream::takes_rifts_stream(request.gpu_capture, request.codec, encoder::encodes_itself) {
        log::info!(
            "capture: GPU capture {}; libwebrtc's capturer",
            if request.gpu_capture {
                "needs a codec VideoToolbox makes"
            } else {
                "is off"
            }
        );
        return Handoff::Fallback(request);
    }
    ffi::hear_log();
    let windows = request.source_type != DesktopCaptureSourceType::Screen;
    let _ = progress.send(Progress::Picking);
    let picked = match pick(windows, command_rx) {
        Pick::Chosen(picked) => picked,
        Pick::Stopped => return Handoff::Done,
        Pick::Cancelled => {
            let _ = progress.send(Progress::Failed(PICKER_CLOSED.to_string()));
            return Handoff::Done;
        }
        Pick::Failed(reason) => {
            log::info!("capture: Apple's picker failed ({reason}); libwebrtc's capturer");
            return Handoff::Fallback(request);
        }
    };
    // Stopped while the picker was up.
    if !matches!(command_rx.try_recv(), Err(TryRecvError::Empty)) {
        return Handoff::Done;
    }
    let _ = progress.send(Progress::Picked);

    let (put, pictures) = latest::channel::<SckPicture>();
    let shared = Arc::new(StreamShared {
        put,
        first: Mutex::new(Some(progress.clone())),
        arrived: AtomicBool::new(false),
        ended: Mutex::new(None),
    });
    let rate = fps.load(Ordering::Relaxed);
    let stream = match Stream::start(&picked, rate, request.capture_cursor, &shared) {
        Ok(stream) => stream,
        Err(reason) => {
            log::warn!("capture: Rift's ScreenCaptureKit stream did not start ({reason}); libwebrtc's capturer");
            // Whose own picker comes up again, which waits on the person.
            let _ = progress.send(Progress::Picking);
            return Handoff::Fallback(request);
        }
    };
    let size = picked.size();
    log::info!(
        "capture: on Rift's ScreenCaptureKit stream, {}x{}, the {}",
        size.width,
        size.height,
        if windows { "window" } else { "screen" }
    );

    // What the processing thread paces to, as the share's rate moves.
    let paced = Arc::new(AtomicU32::new(rate));
    let feeds = slot.clone();
    let pace = paced.clone();
    let processing = thread::Builder::new()
        .name("share-frames".to_string())
        .spawn(move || {
            super::priority::raise_this_thread();
            process(pictures, feeds, pace)
        })
        .expect("no processing thread");

    watch(&stream, &shared, fps, &paced, rate, progress, command_rx);
    // The stream first: nothing comes from it once it has stopped. Then the
    // mailbox, which ends the processing thread, waited for so no picture of
    // this capture reaches the feed of the one a switch started after it.
    drop(stream);
    drop(shared);
    let _ = processing.join();
    drop(picked);
    log::info!("capture: thread exiting");
    Handoff::Done
}

/// Until a stop, or the stream's end: tells the session of an end, and the
/// stream of a new rate.
fn watch(
    stream: &Stream,
    shared: &StreamShared,
    fps: &AtomicU32,
    paced: &AtomicU32,
    mut rate: u32,
    progress: &UnboundedSender<Progress>,
    command_rx: &mpsc::Receiver<Command>,
) {
    loop {
        match command_rx.recv_timeout(POLL) {
            Ok(Command::Terminate) | Err(RecvTimeoutError::Disconnected) => return,
            Err(RecvTimeoutError::Timeout) => {}
        }
        if let Some(reason) = shared.ended.lock().unwrap().take() {
            if shared.arrived.load(Ordering::Relaxed) {
                log::info!("capture: the share is over ({reason}), ending it");
                crate::api::screenshare::emit_screenshare_event(ScreenshareEvent::SourceClosed);
            } else {
                let _ = progress.send(Progress::Failed(reason));
            }
            return;
        }
        let now = fps.load(Ordering::Relaxed);
        if now != rate {
            log::info!("capture: now at most {now} fps");
            paced.store(now, Ordering::Relaxed);
            stream.set_fps(now);
            rate = now;
        }
    }
}

// ── The picker ────────────────────────────────────────────────

/// What Apple's picker chose, held until the stream is done with it.
struct Picked(NonNull<RiftSckPicked>);

// SAFETY: an SCContentFilter, held; read only by the calls below.
unsafe impl Send for Picked {}

impl Picked {
    fn size(&self) -> Size {
        let (mut width, mut height) = (0, 0);
        // SAFETY: held until drop.
        unsafe { ffi::rift_sck_picked_size(self.0.as_ptr(), &mut width, &mut height) };
        Size { width, height }
    }
}

impl Drop for Picked {
    fn drop(&mut self) {
        // SAFETY: freed once, here.
        unsafe { ffi::rift_sck_picked_free(self.0.as_ptr()) };
    }
}

enum Pick {
    Chosen(Picked),
    Cancelled,
    Failed(String),
    /// A stop came while the picker was up, which is taken down.
    Stopped,
}

/// Where the picker's one answer goes: the capture thread, while it waits.
type PickWait = Mutex<Option<mpsc::Sender<Result<Option<Picked>, String>>>>;

/// Puts Apple's picker up and waits for its answer, or for a stop.
fn pick(windows: bool, command_rx: &mpsc::Receiver<Command>) -> Pick {
    let (tx, rx) = mpsc::channel();
    let wait: Arc<PickWait> = Arc::new(Mutex::new(Some(tx)));
    // The picker's answer takes this back. One it never gives, a picker taken
    // down by a stop, leaves it behind: a few bytes, once a share.
    let ctx = Arc::into_raw(wait.clone()) as *mut c_void;
    // SAFETY: `ctx` is handed over for the one answer, which `picked` takes.
    if unsafe { ffi::rift_sck_pick(i32::from(windows), picked, ctx) } != 0 {
        // SAFETY: never handed over, so still this thread's.
        drop(unsafe { Arc::from_raw(ctx as *const PickWait) });
        return Pick::Failed("Apple's picker needs macOS 14".to_string());
    }
    loop {
        match rx.recv_timeout(POLL) {
            Ok(Ok(Some(chosen))) => return Pick::Chosen(chosen),
            Ok(Ok(None)) => return Pick::Cancelled,
            Ok(Err(reason)) => return Pick::Failed(reason),
            Err(RecvTimeoutError::Disconnected) => {
                return Pick::Failed("the picker went without an answer".to_string())
            }
            Err(RecvTimeoutError::Timeout) => {}
        }
        if !matches!(command_rx.try_recv(), Err(TryRecvError::Empty)) {
            // SAFETY: no arguments; it only takes the picker down.
            unsafe { ffi::rift_sck_pick_end() };
            // An answer already on its way is dropped with the channel.
            wait.lock().unwrap().take();
            return Pick::Stopped;
        }
    }
}

/// The picker's answer, on a queue of the system's.
extern "C" fn picked(ctx: *mut c_void, picked: *mut RiftSckPicked, error: *const c_char) {
    // SAFETY: `ctx` is the `PickWait` `pick` handed over, answered once.
    let wait = unsafe { Arc::from_raw(ctx as *const PickWait) };
    let answer = match NonNull::new(picked) {
        Some(picked) => Ok(Some(Picked(picked))),
        None if error.is_null() => Ok(None),
        // SAFETY: a NUL-terminated reason, alive for this call.
        None => Err(unsafe { CStr::from_ptr(error) }
            .to_string_lossy()
            .into_owned()),
    };
    let tx = wait.lock().unwrap_or_else(|p| p.into_inner()).take();
    // Nobody waiting any more: what was chosen is let go of here.
    if let Some(tx) = tx {
        let _ = tx.send(answer);
    }
}

// ── The stream ────────────────────────────────────────────────

/// What ScreenCaptureKit's queue shares with the capture thread.
struct StreamShared {
    /// The processing thread's mailbox. Its loop ends once this is gone.
    put: Putter<SckPicture>,
    /// Told of the first picture, once.
    first: Mutex<Option<UnboundedSender<Progress>>>,
    arrived: AtomicBool,
    /// Why the stream stopped by itself, once it has.
    ended: Mutex<Option<String>>,
}

/// A running stream. Stopped on drop, after which nothing more comes from it.
struct Stream {
    raw: NonNull<RiftSckStream>,
    /// The share of [`StreamShared`] the stream's calls read.
    ctx: *const StreamShared,
}

impl Stream {
    /// Starts capturing `picked` at twice the share's rate (`pacer.rs`).
    fn start(
        picked: &Picked,
        fps: u32,
        cursor: bool,
        shared: &Arc<StreamShared>,
    ) -> Result<Stream, String> {
        let ctx = Arc::into_raw(shared.clone());
        let mut error = [0 as c_char; 256];
        // SAFETY: `picked` is held past the stream; `ctx` stays alive until
        // the stream has stopped (`drop`); `error` is as long as it says.
        let raw = unsafe {
            ffi::rift_sck_start(
                picked.0.as_ptr(),
                pacer::asked_rate(fps) as i32,
                i32::from(cursor),
                on_frame,
                on_stopped,
                ctx as *mut c_void,
                error.as_mut_ptr(),
                error.len(),
            )
        };
        match NonNull::new(raw) {
            Some(raw) => Ok(Stream { raw, ctx }),
            None => {
                // SAFETY: the stream never started, so nothing holds `ctx`.
                drop(unsafe { Arc::from_raw(ctx) });
                Err(ffi::reason(&error, "ScreenCaptureKit did not start"))
            }
        }
    }

    fn set_fps(&self, fps: u32) {
        // SAFETY: live until drop.
        unsafe { ffi::rift_sck_set_fps(self.raw.as_ptr(), pacer::asked_rate(fps) as i32) };
    }
}

impl Drop for Stream {
    fn drop(&mut self) {
        // SAFETY: stopped once; no call comes after it returns, so `ctx` is
        // this side's alone again.
        unsafe {
            ffi::rift_sck_stop(self.raw.as_ptr());
            drop(Arc::from_raw(self.ctx));
        }
    }
}

/// A picture from ScreenCaptureKit's queue.
extern "C" fn on_frame(ctx: *mut c_void, pixel_buffer: *mut c_void) {
    // SAFETY: `ctx` is the stream's `StreamShared`, alive until it stops.
    let shared = unsafe { &*(ctx as *const StreamShared) };
    // SAFETY: a live CVPixelBufferRef, lent for this call.
    let Some(picture) = (unsafe { SckPicture::hold(pixel_buffer) }) else {
        return;
    };
    let size = picture.size();
    if !shows_something(size) {
        return;
    }
    if !shared.arrived.swap(true, Ordering::Relaxed) {
        if let Some(tx) = shared
            .first
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .take()
        {
            let _ = tx.send(Progress::FirstFrame(size));
        }
    }
    // The picture it replaced, or this one once nobody takes them, goes back
    // to the stream here.
    drop(shared.put.put(picture));
}

/// The stream stopped by itself.
extern "C" fn on_stopped(ctx: *mut c_void, error: *const c_char) {
    // SAFETY: as in `on_frame`.
    let shared = unsafe { &*(ctx as *const StreamShared) };
    let reason = if error.is_null() {
        "the stream stopped".to_string()
    } else {
        // SAFETY: a NUL-terminated reason, alive for this call.
        unsafe { CStr::from_ptr(error) }
            .to_string_lossy()
            .into_owned()
    };
    shared
        .ended
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .get_or_insert(reason);
}

// ── Processing ────────────────────────────────────────────────

/// The processing thread: each picture to its feed, paced to the share's
/// rate. The newest is kept until a GPU feed takes it, since the rate gate
/// can leave it out and a new encoder has not had it, and on a still screen
/// nothing newer comes; the last one read from memory is sent again to a raw
/// feed while nothing changes.
fn process(pictures: Taker<SckPicture>, slot: VideoSlot, fps: Arc<AtomicU32>) {
    let mut sender = Sender {
        slot,
        converter: Converter::new(),
        kept: None,
        repeats: Repeats::new(Instant::now()),
        taken: Weak::new(),
    };
    let mut newest: Option<Arc<SckPicture>> = None;
    let mut pacer = Pacer::new();
    let rate = || fps.load(Ordering::Relaxed);
    loop {
        let Some(picture) = pictures.take_timeout(REPEAT_EVERY) else {
            if pictures.closed() {
                break;
            }
            if let Some(picture) = &newest {
                if sender.untaken(picture) {
                    sender.send(picture);
                    continue;
                }
            }
            sender.repeat(Instant::now());
            continue;
        };
        // The older one goes back first, so the stream is short one buffer
        // the less.
        drop(newest.take());
        let Some(picture) = pacer.hold(&pictures, picture, &rate) else {
            break;
        };
        let picture = Arc::new(picture);
        sender.taken = Weak::new();
        sender.send(&picture);
        newest = Some(picture);
    }
}

/// What the processing thread hands pictures on with.
struct Sender {
    slot: VideoSlot,
    converter: Converter,
    /// The size of the last picture read from memory, kept in `converter` to
    /// send again; `None` once one went to the GPU, which repeats its own.
    kept: Option<Size>,
    repeats: Repeats,
    /// The GPU feed that took the newest picture. Held weakly, so a new feed
    /// is never mistaken for one gone at the same address.
    taken: Weak<GpuFeed>,
}

impl Sender {
    /// Whether the feed attached now is owed the newest picture: a GPU feed
    /// that has not had it (a new encoder, or the gate left it out), or a raw
    /// one with nothing kept, a fall back from a GPU feed that took it. A GPU
    /// feed that has had it is asked whether its encoder failed, which tells
    /// the session so; on a still screen nothing else asks (as on Wayland,
    /// `capture_pw.rs`).
    fn untaken(&mut self, picture: &SckPicture) -> bool {
        match self.slot.feed(picture.size()) {
            Some((Feed::Gpu(gpu), _)) => {
                if wants(&self.taken, &gpu) {
                    return true;
                }
                gpu.failed();
                false
            }
            Some((Feed::Raw(_), _)) => self.kept.is_none(),
            None => false,
        }
    }

    /// `picture` to the feed for its size, or read and kept for one not
    /// there yet.
    fn send(&mut self, picture: &Arc<SckPicture>) {
        let size = picture.size();
        // Asked on every picture: the session swaps in a new feed when the
        // size or the codec changes mid-share.
        match self.slot.feed(size) {
            Some((Feed::Gpu(gpu), target)) => {
                if gpu.send(Picture::Surface(picture.clone()), target, now_us()) {
                    self.taken = Arc::downgrade(&gpu);
                }
                self.converter.forget();
                self.kept = None;
            }
            Some((feed, target)) => {
                let converter = &mut self.converter;
                if picture
                    .read(|data, stride| {
                        converter.send(data, stride, ByteOrder::Bgrx, size, feed, target);
                    })
                    .is_none()
                {
                    log::warn!("capture: a picture could not be read from memory");
                }
                self.kept = self.converter.kept();
            }
            None => {
                let converter = &mut self.converter;
                picture.read(|data, stride| converter.keep(data, stride, ByteOrder::Bgrx, size));
                self.kept = self.converter.kept();
            }
        }
        self.repeats.fresh(Instant::now());
    }

    /// The last picture read from memory again, once it is due.
    fn repeat(&mut self, now: Instant) {
        let Some(size) = self.kept.filter(|_| self.repeats.due(now)) else {
            return;
        };
        if let Some((feed, target)) = self.slot.feed(size) {
            self.converter.send_kept(feed, target);
        }
        self.repeats.repeated(now);
    }
}

/// Whether `feed` has yet to take the newest picture, `taken` being the feed
/// that did (as `capture_pw::Taken` asks).
fn wants<T>(taken: &Weak<T>, feed: &Arc<T>) -> bool {
    !Weak::ptr_eq(taken, &Arc::downgrade(feed))
}
