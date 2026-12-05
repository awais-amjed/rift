//! A watched share's picture decoded on the GPU, by Rift's FFmpeg library,
//! instead of by libwebrtc on the CPU.
//!
//! The process's LiveKit runtime is chosen once, at start ([`choose`]): where
//! a GPU decoder is there, it decodes nothing (pass-through, `RIFT.md` in the
//! LiveKit fork), and each watched share's picture is read still encoded, on a
//! thread of its own ([`feed`]), decoded on the GPU the screen is drawn with,
//! and handed to the runner: on Linux as DMA-BUFs from Intel or AMD, and from
//! NVIDIA as CUDA's memory, which the runner has copied into its GL textures
//! on the GPU; on Windows as a slice of the decoder's D3D11 textures, decoded
//! on the runner's own device. Nothing comes to the CPU. The
//! runtime cannot change while a room holds it, so the choice is the
//! process's: the share connections only send, and never notice.
//!
//! Where there is none, libwebrtc decodes as before (`session::show`): on the
//! Mac always, where its decoder is VideoToolbox, on the GPU already. A
//! share the GPU cannot decode ends the watch connection for the call, and
//! the app watches through the call's own connection, as for any other
//! failure.
use super::frames;
use super::session;
use futures_util::StreamExt;
use livekit::prelude::RemoteVideoTrack;
use livekit::webrtc::peer_connection_factory::VideoDecoderBackend;
use livekit::webrtc::video_frame::{EncodedFrameType, EncodedVideoCodec};
use livekit::webrtc::video_stream::native::{
    NativeEncodedVideoStream, NativeEncodedVideoStreamOptions, ReceivedEncodedFrame,
};
use std::sync::OnceLock;
use std::thread;
use std::time::{Duration, Instant};
use tokio::sync::oneshot;

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "macos")]
mod macos;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "linux")]
pub(crate) use linux::Gpu;
#[cfg(target_os = "linux")]
use linux::{device, libwebrtc_plays_on_gpu, DecodeError, Decoder};
#[cfg(target_os = "macos")]
pub(crate) use macos::Gpu;
#[cfg(target_os = "macos")]
use macos::{device, libwebrtc_plays_on_gpu, DecodeError, Decoder};
#[cfg(windows)]
pub(crate) use windows::runner_device;
#[cfg(all(test, windows))]
pub(crate) use windows::tests::{slice_holds, RunnerDeviceInPlace};
#[cfg(windows)]
pub(crate) use windows::Gpu;
#[cfg(windows)]
use windows::{device, libwebrtc_plays_on_gpu, DecodeError, Decoder};

/// How far the decoder may fall behind before the stream flushes what waits
/// and asks for a keyframe: half a second at 60 pictures a second. Only a
/// stalled GPU gets there.
const PENDING_FRAMES: usize = 30;

/// Keyframes in a row that may fail to decode before the GPU is given up on.
const KEYFRAMES_TRIED: u32 = 3;

/// How often a keyframe is asked for while waiting for one.
const ASK_EVERY: Duration = Duration::from_secs(1);

/// A flushed backlog this soon after the last is the decoder falling behind
/// again, not a passing stall.
const BEHIND_AGAIN_WITHIN: Duration = Duration::from_secs(10);

/// The longest a decoder that keeps falling behind waits after a flush before
/// asking for a keyframe. A share is one stream, so each keyframe goes to every
/// viewer, and the sharer's rate gate leaves pictures out to pay for it.
const MOST_WAIT_AFTER_FLUSH: Duration = Duration::from_secs(4);

/// The codecs a share arrives in that the GPU decodes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Codec {
    H264,
    H265,
    Vp8,
    Vp9,
}

impl Codec {
    fn of(codec: EncodedVideoCodec) -> Option<Codec> {
        match codec {
            EncodedVideoCodec::H264 => Some(Codec::H264),
            EncodedVideoCodec::H265 => Some(Codec::H265),
            EncodedVideoCodec::VP8 => Some(Codec::Vp8),
            EncodedVideoCodec::VP9 => Some(Codec::Vp9),
            _ => None,
        }
    }
}

static GPU: OnceLock<Option<Gpu>> = OnceLock::new();

/// Decides, once and before any room, whether watched shares decode on the
/// GPU. `RIFT_WATCH_DECODE=cpu` keeps libwebrtc's decoder, to compare.
pub(crate) fn choose() {
    GPU.get_or_init(|| {
        let gpu = if std::env::var("RIFT_WATCH_DECODE").as_deref() == Ok("cpu") {
            Err("RIFT_WATCH_DECODE=cpu".to_string())
        } else {
            device()
        };
        let gpu = match gpu {
            Ok(gpu) => gpu,
            Err(why) => {
                // The Mac's libwebrtc decodes on the GPU itself.
                #[cfg(target_os = "macos")]
                log::info!("watching: libwebrtc decodes shares itself ({why})");
                #[cfg(not(target_os = "macos"))]
                log::info!("watching: shares decode on the CPU ({why})");
                return None;
            }
        };
        match livekit::webrtc::set_video_decoder_backend(VideoDecoderBackend::PassThrough) {
            Ok(()) => {
                log::info!("watching: shares decode on the GPU ({gpu})");
                Some(gpu)
            }
            Err(e) => {
                log::warn!("watching: shares decode on the CPU ({e})");
                None
            }
        }
    });
}

/// The GPU watched shares decode on, when they do: the runtime then decodes
/// nothing itself.
pub(crate) fn gpu() -> Option<&'static Gpu> {
    GPU.get()?.as_ref()
}

/// Whether a share in `codec` would reach the screen here decoded on the GPU: the
/// GPU that watched shares decode on says it decodes `codec`, and the runner draws
/// that GPU's pictures. For H265 nothing else here could play it: the call's own
/// connection has no decoder for it, nor has libwebrtc's on this connection. For
/// H264 libwebrtc's could, on the CPU, which Rift does not use (`CALLS.md`,
/// "Stepping a share down"). On the Mac libwebrtc's own decoder is the GPU's:
/// VideoToolbox, for both.
pub(crate) fn plays_on_gpu(codec: Codec) -> bool {
    gpu().is_some_and(|gpu| gpu.drawn_by_runner() && gpu.decodes(codec) == Some(true))
        || libwebrtc_plays_on_gpu(codec)
}

/// A share's picture being decoded. Dropped, it stops: the thread ends at
/// its next frame or wait.
pub(crate) struct Feed {
    _stop: oneshot::Sender<()>,
}

/// Decodes `track` on `gpu` into `texture`, on a thread of its own.
/// Called inside the runtime, whose handle the thread reads the track with.
pub(crate) fn feed(
    track: RemoteVideoTrack,
    texture: u64,
    identity: String,
    gpu: &'static Gpu,
) -> Option<Feed> {
    let (stop, stopped) = oneshot::channel();
    let runtime = tokio::runtime::Handle::current();
    let mut options = NativeEncodedVideoStreamOptions::default();
    options.max_pending_frames = Some(PENDING_FRAMES);
    options.reader_asks_after_flush = true;
    let stream = NativeEncodedVideoStream::new(track.rtc_track(), options);
    thread::Builder::new()
        .name("rift-watch-decode".to_string())
        .spawn(move || {
            // Read here, not on the runtime: a decoder slower than the share
            // leaves frames waiting in the stream, which flushes them whole
            // and asks for a keyframe, rather than losing single frames
            // later ones depend on.
            let mut stream = stream;
            let mut stopped = stopped;
            let next = || {
                runtime.block_on(async {
                    tokio::select! {
                        frame = stream.next() => frame,
                        _ = &mut stopped => None,
                    }
                })
            };
            decode(next, texture, &identity, gpu);
        })
        .map_err(|e| log::warn!("watching: no thread to decode on: {e}"))
        .ok()?;
    Some(Feed { _stop: stop })
}

fn decode(
    mut next: impl FnMut() -> Option<ReceivedEncodedFrame>,
    texture: u64,
    identity: &str,
    gpu: &Gpu,
) {
    let mut chain = Chain::default();
    let mut decoder: Option<Decoder> = None;
    let mut size = (0, 0);
    let mut asking = Asking::default();
    let mut received: u32 = 0;
    while let Some(frame) = next() {
        received = received.saturating_add(1);
        stall_for_test(received);
        let Some(codec) = Codec::of(frame.codec) else {
            give_up(
                texture,
                identity,
                &format!("{:?} is not decoded on the GPU", frame.codec),
            );
            return;
        };
        let key = frame.frame_type == EncodedFrameType::Key;
        #[cfg(test)]
        if key {
            test_hooks::KEYFRAMES.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        }
        if frame.after_flush {
            match asking.flushed(Instant::now()) {
                None => log::info!(
                    "watching: decoding fell {PENDING_FRAMES} {codec:?} frames behind, \
                     asking for a keyframe"
                ),
                Some(wait) => log::info!(
                    "watching: decoding fell {PENDING_FRAMES} {codec:?} frames behind again, \
                     asking for a keyframe in {:.1} s",
                    wait.as_secs_f32()
                ),
            }
        } else if frame.after_gap && !key && !chain.broken {
            log::info!("watching: {codec:?} frames were lost, waiting for a keyframe");
        }
        match chain.next(codec, key, frame.after_gap) {
            Next::Wait => {
                log::debug!("watching: {codec:?} frame before a keyframe, skipped");
                ask_for_keyframe(&frame, &mut asking);
                continue;
            }
            Next::Open => match Decoder::open(codec, gpu) {
                Ok(opened) => {
                    log::info!("watching: decoding {codec:?} on {}", opened.driver());
                    decoder = Some(opened);
                }
                Err(why) => {
                    give_up(texture, identity, &why);
                    return;
                }
            },
            Next::Decode => {}
        }
        let Some(decoder) = decoder.as_mut() else {
            continue;
        };
        slow_for_test();
        match decoder.decode(frame.payload(), frame.timestamp_us) {
            Ok(pictures) => {
                chain.decoded(key);
                for picture in pictures {
                    session::picture_size(identity, &mut size, picture.size());
                    if !frames::deliver(texture, picture) {
                        return;
                    }
                }
            }
            Err(DecodeError::NoGpuDecoder) => {
                give_up(
                    texture,
                    identity,
                    &format!("the GPU cannot decode this {codec:?}"),
                );
                return;
            }
            Err(DecodeError::Failed(err)) => {
                let lost = decoder.device_lost();
                if !chain.failed(key, lost) {
                    let why = if lost {
                        format!("the GPU device was lost ({err})")
                    } else {
                        format!("{codec:?} keyframes did not decode ({err})")
                    };
                    give_up(texture, identity, &why);
                    return;
                }
                log::warn!("watching: a picture did not decode ({err}), waiting for a keyframe");
                ask_for_keyframe(&frame, &mut asking);
            }
        }
    }
}

/// Debug builds only: `RIFT_WATCH_DECODE_STALL_AT=<n>` stops the decoder for
/// two seconds at its n-th frame, as a stalled GPU would, so the stream
/// flushing its backlog can be seen in the app.
#[cfg(debug_assertions)]
fn stall_for_test(received: u32) {
    static AT: OnceLock<Option<u32>> = OnceLock::new();
    let at = AT.get_or_init(|| {
        std::env::var("RIFT_WATCH_DECODE_STALL_AT")
            .ok()?
            .parse()
            .ok()
    });
    if *at == Some(received) {
        log::info!("watching: stalling the decoder for 2 s (RIFT_WATCH_DECODE_STALL_AT)");
        thread::sleep(Duration::from_secs(2));
    }
}

#[cfg(not(debug_assertions))]
fn stall_for_test(_received: u32) {}

/// Tests only: [`test_hooks::DECODE_MS`] makes each decode take that long, as a
/// GPU too busy to keep up with the share does.
#[cfg(test)]
fn slow_for_test() {
    let ms = test_hooks::DECODE_MS.load(std::sync::atomic::Ordering::Relaxed);
    if ms > 0 {
        thread::sleep(Duration::from_millis(ms));
    }
}

#[cfg(not(test))]
fn slow_for_test() {}

#[cfg(test)]
pub(crate) mod test_hooks {
    use std::sync::atomic::{AtomicU32, AtomicU64};

    /// How long each decode takes on top of its own time.
    pub(crate) static DECODE_MS: AtomicU64 = AtomicU64::new(0);
    /// Keyframes received.
    pub(crate) static KEYFRAMES: AtomicU32 = AtomicU32::new(0);
}

fn ask_for_keyframe(frame: &ReceivedEncodedFrame, asking: &mut Asking) {
    if asking.may_ask(Instant::now()) {
        frame.request_keyframe();
    }
}

/// When a keyframe may be asked for. A decoder that keeps falling behind
/// waits longer after each flush: the keyframe would reach every viewer, and
/// this one would fall behind again soon after it. One that keeps up again
/// for [`BEHIND_AGAIN_WITHIN`] asks at once. A flush before the last one's
/// ask leaves that ask where it was: each one put it off again, and a decoder
/// falling behind more often than the wait never asked while it did.
#[derive(Debug, Default)]
struct Asking {
    /// No ask before this.
    not_before: Option<Instant>,
    last_flush: Option<Instant>,
    wait: Duration,
    /// A flush's wait runs, and no keyframe was asked for since.
    waiting: bool,
}

impl Asking {
    /// The stream flushed the backlog. The wait before asking, when this is
    /// falling behind again.
    fn flushed(&mut self, now: Instant) -> Option<Duration> {
        let again = self
            .last_flush
            .is_some_and(|at| now.duration_since(at) < BEHIND_AGAIN_WITHIN);
        self.last_flush = Some(now);
        if !again {
            self.wait = Duration::ZERO;
            self.not_before = None;
            self.waiting = false;
            return None;
        }
        if let Some(at) = self.not_before.filter(|_| self.waiting) {
            return Some(at.saturating_duration_since(now));
        }
        self.wait = (self.wait * 2).clamp(ASK_EVERY, MOST_WAIT_AFTER_FLUSH);
        self.not_before = Some(now + self.wait);
        self.waiting = true;
        Some(self.wait)
    }

    /// Whether to ask now; if so, the next ask waits [`ASK_EVERY`].
    fn may_ask(&mut self, now: Instant) -> bool {
        if self.not_before.is_some_and(|at| now < at) {
            return false;
        }
        self.not_before = Some(now + ASK_EVERY);
        self.waiting = false;
        true
    }
}

/// The GPU cannot show this share: the app watches the call's way instead.
/// Nothing when [texture] was closed meanwhile, as when the share was
/// unwatched while a decode was in flight: the connection is not this
/// share's to give up, and may be showing others.
fn give_up(texture: u64, identity: &str, why: &str) {
    if !frames::is_open(texture) {
        log::info!("watching: a decode for a share no longer watched failed: {why}");
        return;
    }
    log::warn!("watching: not decoding on the GPU: {why}");
    session::lost(&format!("decoding {identity} on the GPU failed: {why}"));
}

/// What to do with a received frame.
#[derive(Debug, PartialEq, Eq)]
enum Next {
    /// Skip it: the decoder needs a keyframe first.
    Wait,
    /// Open a decoder for its codec, then decode it.
    Open,
    Decode,
}

/// Where the stream's reference chain stands: which codec the decoder was
/// opened for, and whether a picture failed or frames were lost since the
/// last keyframe, after which only a keyframe decodes cleanly. Decoded
/// against references thrown away, the picture smears until one comes.
#[derive(Default)]
struct Chain {
    codec: Option<Codec>,
    broken: bool,
    failed_keyframes: u32,
}

impl Chain {
    /// [after_gap]: the stream lost frames this one may build on, a flushed
    /// backlog above all, and no keyframe has come since.
    fn next(&mut self, codec: Codec, key: bool, after_gap: bool) -> Next {
        if after_gap && !key {
            self.broken = true;
        }
        if self.codec != Some(codec) {
            if !key {
                return Next::Wait;
            }
            *self = Chain {
                codec: Some(codec),
                ..Chain::default()
            };
            return Next::Open;
        }
        if self.broken && !key {
            return Next::Wait;
        }
        Next::Decode
    }

    fn decoded(&mut self, key: bool) {
        if key {
            self.broken = false;
            self.failed_keyframes = 0;
        }
    }

    /// A picture did not decode. False once keyframes keep failing, which
    /// no later keyframe would fix, and at once when the device it decodes
    /// on was removed.
    fn failed(&mut self, key: bool, device_lost: bool) -> bool {
        self.broken = true;
        if device_lost {
            return false;
        }
        if key {
            self.failed_keyframes += 1;
        }
        self.failed_keyframes < KEYFRAMES_TRIED
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn asks_at_most_once_a_second() {
        let start = Instant::now();
        let mut asking = Asking::default();
        assert!(asking.may_ask(start));
        assert!(!asking.may_ask(start + Duration::from_millis(900)));
        assert!(asking.may_ask(start + Duration::from_millis(1000)));
    }

    #[test]
    fn a_first_flush_asks_at_once() {
        let start = Instant::now();
        let mut asking = Asking::default();
        assert!(asking.may_ask(start));
        assert_eq!(asking.flushed(start + Duration::from_millis(100)), None);
        assert!(
            asking.may_ask(start + Duration::from_millis(100)),
            "the backlog is lost: ask even though one was asked for just now"
        );
    }

    #[test]
    fn falling_behind_again_waits_longer_each_time() {
        let start = Instant::now();
        let at = |secs: u64| start + Duration::from_secs(secs);
        let mut asking = Asking::default();
        assert_eq!(asking.flushed(at(0)), None);
        assert!(asking.may_ask(at(0)));
        let mut now = 0;
        for want in [1, 2, 4, 4] {
            now += 3;
            assert_eq!(asking.flushed(at(now)), Some(Duration::from_secs(want)));
            assert!(!asking.may_ask(at(now)));
            assert!(!asking.may_ask(at(now + want) - Duration::from_millis(1)));
            assert!(asking.may_ask(at(now + want)));
            now += want;
        }
        // Keeping up for long enough: the next flush is a passing stall.
        assert_eq!(asking.flushed(at(now + 10)), None);
        assert!(asking.may_ask(at(now + 10)));
    }

    #[test]
    fn falling_behind_before_the_ask_does_not_put_it_off() {
        // Falls every 2 s, closer together than the longest wait. Each fall
        // gets its ask within MOST_WAIT_AFTER_FLUSH. Seen on Windows 10 (Nov
        // 20): every fall moved the ask 4 s on, so none came while they lasted.
        let start = Instant::now();
        let mut asking = Asking::default();
        let mut asks = Vec::new();
        for tick in 0..=300u64 {
            let now = start + Duration::from_millis(tick * 100);
            if tick % 20 == 0 {
                asking.flushed(now);
            }
            if asking.may_ask(now) {
                asks.push(now);
            }
        }
        for fall in (0..=300u64).step_by(20) {
            let fall = start + Duration::from_millis(fall * 100);
            assert!(
                asks.iter()
                    .any(|&ask| ask >= fall && ask <= fall + MOST_WAIT_AFTER_FLUSH),
                "no keyframe asked within {MOST_WAIT_AFTER_FLUSH:?} of the fall at {:?}",
                fall - start
            );
        }
    }

    #[test]
    fn a_stream_joined_mid_way_waits_for_a_keyframe() {
        let mut chain = Chain::default();
        assert_eq!(chain.next(Codec::H264, false, false), Next::Wait);
        assert_eq!(chain.next(Codec::H264, true, false), Next::Open);
        assert_eq!(chain.next(Codec::H264, false, false), Next::Decode);
    }

    #[test]
    fn a_failed_picture_waits_for_the_next_keyframe() {
        let mut chain = Chain::default();
        chain.next(Codec::Vp9, true, false);
        assert!(chain.failed(false, false));
        assert_eq!(chain.next(Codec::Vp9, false, false), Next::Wait);
        assert_eq!(chain.next(Codec::Vp9, true, false), Next::Decode);
        chain.decoded(true);
        assert_eq!(chain.next(Codec::Vp9, false, false), Next::Decode);
    }

    #[test]
    fn a_flushed_backlog_waits_for_the_next_keyframe() {
        // A decoder 30 frames behind loses the backlog; the frames after it
        // reference ones it never saw, and the stream marks them.
        let mut chain = Chain::default();
        chain.next(Codec::H264, true, false);
        chain.decoded(true);
        assert_eq!(chain.next(Codec::H264, false, false), Next::Decode);
        assert_eq!(chain.next(Codec::H264, false, true), Next::Wait);
        assert_eq!(
            chain.next(Codec::H264, false, false),
            Next::Wait,
            "still nothing to build on until a keyframe"
        );
        assert_eq!(chain.next(Codec::H264, true, true), Next::Decode);
        chain.decoded(true);
        assert_eq!(chain.next(Codec::H264, false, false), Next::Decode);
    }

    #[test]
    fn keyframes_that_keep_failing_give_up() {
        let mut chain = Chain::default();
        chain.next(Codec::H264, true, false);
        assert!(chain.failed(true, false));
        assert!(chain.failed(true, false));
        assert!(!chain.failed(true, false));
    }

    #[test]
    fn a_lost_device_gives_up_at_the_first_failure() {
        // No keyframe decodes on a removed device; waiting for three only
        // kept the share blank for seconds before the call took it.
        let mut chain = Chain::default();
        chain.next(Codec::H264, true, false);
        chain.decoded(true);
        assert!(!chain.failed(false, true));
        let mut chain = Chain::default();
        chain.next(Codec::Vp9, true, false);
        assert!(!chain.failed(true, true));
    }

    #[test]
    fn a_keyframe_that_decodes_forgives_the_ones_before() {
        let mut chain = Chain::default();
        chain.next(Codec::H264, true, false);
        assert!(chain.failed(true, false));
        assert!(chain.failed(true, false));
        chain.decoded(true);
        assert!(chain.failed(true, false));
        assert!(chain.failed(true, false));
    }

    #[test]
    fn a_new_codec_opens_a_new_decoder_at_its_keyframe() {
        let mut chain = Chain::default();
        chain.next(Codec::Vp9, true, false);
        assert!(chain.failed(false, false));
        assert_eq!(chain.next(Codec::H264, false, false), Next::Wait);
        assert_eq!(chain.next(Codec::H264, true, false), Next::Open);
        assert_eq!(chain.next(Codec::H264, false, false), Next::Decode);
    }
}
