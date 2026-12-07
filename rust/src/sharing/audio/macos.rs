//! macOS: the sound of what Apple's share picker chose, through
//! ScreenCaptureKit, with Rift's own sound left out.
//!
//! A Mac share is picked in Apple's picker (`HostPlatform.picksShareSourceInApp`
//! is false), on libwebrtc's capturer and on Rift's own stream alike, and the
//! picker is one for the whole app that tells every listener what was picked.
//! So the sound needs no list and no second picker: [`picking`] starts
//! listening before a capture opens, the pick lands here ([`newest_pick`]), the
//! share's selection takes it once the picture has come
//! (`AudioSelection::picked`), and the sound is an audio-only stream on the
//! same `SCContentFilter` (`macos.m`). ScreenCaptureKit's audio is per
//! application: a whole screen carries every app's sound, a window its app's,
//! as Windows takes a window's process. It asks for nothing more than the
//! picker already granted.
use super::macos_block::{Layout, Sample, ToShare};
use super::{AudioCapture, AudioCaptureHandle, Command, Opened, Pcm};
use livekit::prelude::*;
use std::ffi::{c_char, c_void, CStr};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, RecvTimeoutError};
use std::sync::{Arc, Mutex, Once};
use std::thread;
use std::time::Duration;
use tokio::sync::mpsc::error::TrySendError;
use tokio::sync::mpsc::Sender as FrameSender;

/// How often the capture thread looks up to see whether the share or the
/// stream ended; the sound itself arrives on ScreenCaptureKit's queue.
const LOOK_EVERY: Duration = Duration::from_millis(100);

const MAX_BUFFERS: usize = 8;

// `macos.m`'s numbers for how a sample is stored.
const FLOAT32: u32 = 0;
const INT16: u32 = 1;
const INT32: u32 = 2;

/// One block as ScreenCaptureKit sent it: `RiftSoundBlock` in `macos.m`,
/// which checks the same layout.
#[repr(C)]
struct Block {
    rate: f64,
    channels: u32,
    frames: u32,
    format: u32,
    interleaved: u32,
    buffers: u32,
    data: [*const c_void; MAX_BUFFERS],
    bytes: [u32; MAX_BUFFERS],
}

const _: () = assert!(std::mem::size_of::<Block>() == 128);
const _: () = assert!(std::mem::offset_of!(Block, data) == 32);
const _: () = assert!(std::mem::offset_of!(Block, bytes) == 96);

type Picked = extern "C" fn(filter: *mut c_void);
type Heard = extern "C" fn(ctx: *mut c_void, block: *const Block);
type Stopped = extern "C" fn(ctx: *mut c_void, why: *const c_char);

extern "C" {
    fn rift_share_sound_listen(picked: Picked) -> i32;
    fn rift_share_sound_release(filter: *mut c_void);
    fn rift_share_sound_start(
        filter: *mut c_void,
        heard: Heard,
        stopped: Stopped,
        ctx: *mut c_void,
        error: *mut c_char,
        error_len: usize,
    ) -> *mut c_void;
    fn rift_share_sound_stop(handle: *mut c_void);
}

// ── What the picker chose ─────────────────────────────────────

/// What Apple's picker chose for a capture: its `SCContentFilter`, held.
/// Two selections carry the same sound when they hold the same pick
/// ([`same_pick`]): every pick is a new filter.
pub(crate) struct PickedContent(*mut c_void);

// SAFETY: an immutable Objective-C object, only retained and released, which
// may be done on any thread.
unsafe impl Send for PickedContent {}
unsafe impl Sync for PickedContent {}

impl Drop for PickedContent {
    fn drop(&mut self) {
        // SAFETY: the retained filter `macos.m` handed over, released once.
        unsafe { rift_share_sound_release(self.0) };
    }
}

impl std::fmt::Debug for PickedContent {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("PickedContent")
    }
}

/// The newest pick for a new capture, until the next capture begins.
static NEWEST: Mutex<Option<Arc<PickedContent>>> = Mutex::new(None);

/// Called before a share's capture opens, which is when the picker comes up:
/// listens to the picker from then on, and forgets the last capture's pick,
/// so a capture whose picker never answers is never given another's sound.
pub(crate) fn picking() {
    static LISTENING: Once = Once::new();
    LISTENING.call_once(|| {
        // SAFETY: `heard_pick` lives for the program.
        if unsafe { rift_share_sound_listen(heard_pick) } == 0 {
            log::warn!("audio: no share picker to listen to, so no sound with a share");
        }
    });
    *NEWEST.lock().unwrap_or_else(|e| e.into_inner()) = None;
}

/// The newest pick, for a selection made once the capture has its picture.
pub(crate) fn newest_pick() -> Option<Arc<PickedContent>> {
    NEWEST.lock().unwrap_or_else(|e| e.into_inner()).clone()
}

/// Whether two selections hold the same pick.
pub(crate) fn same_pick(a: &Option<Arc<PickedContent>>, b: &Option<Arc<PickedContent>>) -> bool {
    match (a, b) {
        (None, None) => true,
        (Some(a), Some(b)) => Arc::ptr_eq(a, b),
        _ => false,
    }
}

/// A pick, on the picker's thread.
extern "C" fn heard_pick(filter: *mut c_void) {
    let picked = Arc::new(PickedContent(filter));
    *NEWEST.lock().unwrap_or_else(|e| e.into_inner()) = Some(picked);
}

// ── The sound ─────────────────────────────────────────────────

pub(crate) async fn start(room: &Room, request: AudioCapture) -> Option<AudioCaptureHandle> {
    let Some(picked) = request.selection.picked.clone() else {
        log::warn!("audio: nothing was heard from Apple's share picker, so there is no sound");
        return None;
    };
    log::info!("audio: capturing the sound of what was picked, Rift's own left out");
    super::publish_and_feed(
        room,
        Box::new(move |commands, frames, opened| {
            thread::Builder::new()
                .name("share-audio".to_string())
                .spawn(move || run_capture(picked, commands, frames, opened))
                .expect("no audio capture thread")
        }),
        &request.track_name,
        request.on_ended,
    )
    .await
}

/// What the stream's callbacks reach, owned by the capture thread and lent
/// to `macos.m` until its stop has returned.
struct Feed {
    frames: FrameSender<Pcm>,
    to_share: Mutex<ToShare>,
    /// The stream ended by itself: the picked window closed, or macOS took
    /// the capture away.
    stopped: AtomicBool,
    /// Said once: a block in a shape this cannot read.
    told_unreadable: AtomicBool,
    /// Said once per run of blocks the feed had no room for.
    told_full: AtomicBool,
}

fn run_capture(
    picked: Arc<PickedContent>,
    commands: Receiver<Command>,
    frames: FrameSender<Pcm>,
    opened: Opened,
) {
    let feed = Box::new(Feed {
        frames,
        to_share: Mutex::new(ToShare::default()),
        stopped: AtomicBool::new(false),
        told_unreadable: AtomicBool::new(false),
        told_full: AtomicBool::new(false),
    });
    let ctx = (&*feed as *const Feed).cast_mut().cast::<c_void>();
    let mut error = [0 as c_char; 256];
    // SAFETY: the filter is held by `picked` for the whole call, `ctx` stays
    // valid until `rift_share_sound_stop` has returned, and `error` is as
    // long as it says.
    // In a pool of its own, as the stop below: this thread drains none.
    let handle = crate::autorelease::pooled(|| unsafe {
        rift_share_sound_start(picked.0, heard, stopped, ctx, error.as_mut_ptr(), error.len())
    });
    if handle.is_null() {
        // SAFETY: `macos.m` wrote a C string into `error` with snprintf.
        let why = unsafe { CStr::from_ptr(error.as_ptr()) }.to_string_lossy();
        log::warn!("audio: {why}");
        return;
    }
    opened.say();
    loop {
        match commands.recv_timeout(LOOK_EVERY) {
            Ok(Command::Terminate) | Err(RecvTimeoutError::Disconnected) => break,
            Err(RecvTimeoutError::Timeout) => {}
        }
        if feed.stopped.load(Ordering::SeqCst) {
            // Leaving is what tells the feed task the source went away.
            break;
        }
        if feed.frames.is_closed() {
            break;
        }
    }
    // SAFETY: the handle `rift_share_sound_start` gave, stopped once. After
    // it returns no callback touches `feed`.
    crate::autorelease::pooled(|| unsafe { rift_share_sound_stop(handle) });
    drop(feed);
    log::info!("audio: capture thread exiting");
}

/// A block of sound, on ScreenCaptureKit's queue.
extern "C" fn heard(ctx: *mut c_void, block: *const Block) {
    // SAFETY: the `Feed` lent in `run_capture`, alive until the stop returns;
    // the block is `macos.m`'s for the length of the call.
    let (feed, block) = unsafe { (&*ctx.cast::<Feed>(), &*block) };
    let sample = match block.format {
        FLOAT32 => Sample::F32,
        INT16 => Sample::I16,
        INT32 => Sample::I32,
        _ => {
            if !feed.told_unreadable.swap(true, Ordering::Relaxed) {
                log::warn!("audio: ScreenCaptureKit sent sound in a shape Rift cannot read");
            }
            return;
        }
    };
    let layout = Layout {
        rate: block.rate.round() as u32,
        channels: block.channels as usize,
        sample,
        interleaved: block.interleaved != 0,
    };
    let count = (block.buffers as usize).min(MAX_BUFFERS);
    let buffers: Vec<&[u8]> = (0..count)
        .map(|i| {
            if block.data[i].is_null() {
                &[][..]
            } else {
                // SAFETY: `macos.m` says the buffer holds this many bytes, and
                // keeps it for the length of the call.
                unsafe {
                    std::slice::from_raw_parts(block.data[i].cast::<u8>(), block.bytes[i] as usize)
                }
            }
        })
        .collect();
    let samples = feed
        .to_share
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .convert(layout, &buffers, block.frames as usize);
    if samples.is_empty() {
        return;
    }
    // Never waits: ScreenCaptureKit's queue is not to be held up, and a feed
    // this far behind would drop the block to catch up anyway.
    match feed.frames.try_send(Pcm::read_now(samples)) {
        Ok(()) => feed.told_full.store(false, Ordering::Relaxed),
        Err(TrySendError::Full(_)) => {
            if !feed.told_full.swap(true, Ordering::Relaxed) {
                log::info!("audio: the feed is behind; dropping sound to keep up");
            }
        }
        Err(TrySendError::Closed(_)) => {}
    }
}

/// The stream ended by itself, on ScreenCaptureKit's queue.
extern "C" fn stopped(ctx: *mut c_void, why: *const c_char) {
    // SAFETY: as in `heard`; `why` is a C string lent for the call.
    let (feed, why) = unsafe { (&*ctx.cast::<Feed>(), CStr::from_ptr(why).to_string_lossy()) };
    log::info!("audio: the share's sound stream stopped: {why}");
    feed.stopped.store(true, Ordering::SeqCst);
}
