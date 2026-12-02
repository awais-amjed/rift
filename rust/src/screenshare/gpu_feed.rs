//! The GPU path of a share: pictures in NV12, or still on the GPU, to the
//! hardware encoder, its H264 or H265 out to a pre-encoded LiveKit source,
//! and WebRTC's keyframe and bitrate requests back the other way. Pictures the
//! encoder would make too much of are left out on the way in ([`RateGate`]),
//! and a share that keeps leaving them out steps down to a smaller picture or
//! fewer of them ([`StepDown`]).
#[cfg(target_os = "windows")]
use super::capture_wgc::WgcPicture;
use super::encoder::{
    h264, Encoded, EncodedSink, EncoderSettings, GpuCodec, GpuEncoder, KeyframeWanted, Nv12Frame,
};
#[cfg(target_os = "linux")]
use super::encoder::{DmaBufFrame, EncoderInput};
#[cfg(target_os = "macos")]
use super::encoder::{EncoderInput, SurfaceFrame};
#[cfg(target_os = "windows")]
use super::encoder::{EncoderInput, WgcFrame};
#[cfg(target_os = "macos")]
use super::mac_share::SckPicture;
use super::pixels::ByteOrder;
#[cfg(target_os = "linux")]
use super::pw_stream::PwPicture;
use super::rate_gate::RateGate;
use super::resolution::Size;
use super::step_down::{Change, StepDown, Stepped};
use livekit::webrtc::native::yuv_helper;
use livekit::webrtc::prelude::I420Buffer;
use livekit::webrtc::video_frame::{EncodedFrameType, EncodedVideoCodec, EncodedVideoFrame};
use livekit::webrtc::video_source::native::NativeVideoSource;
use livekit::webrtc::video_source::VideoResolution;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Instant;

/// A running GPU encoder, and what to do if it stops working.
pub(crate) struct GpuFeed {
    encoder: GpuEncoder,
    /// Called once, from the processing thread, when the encoder fails.
    on_failed: Box<dyn Fn() + Send + Sync>,
    reported: AtomicBool,
    /// What the encoder has made against WebRTC's target, filled from the
    /// encoder's side and asked before each picture.
    gate: Arc<Mutex<RateGate>>,
    /// Where the share is on its ladder, kept by the session across the
    /// encoders it opens for one track.
    step: Arc<Mutex<StepDown>>,
    /// Called, from the processing thread, when the share steps to another
    /// size: the session opens an encoder for it.
    on_resize: Box<dyn Fn() + Send + Sync>,
    /// Asked, for the gate's log line, how often the chain of frames broke
    /// before WebRTC's encoder: each break cost a keyframe.
    source: NativeVideoSource,
}

impl GpuFeed {
    /// Open the first hardware encoder that takes these settings, feeding
    /// `source`, at the size `step` is on. Blocks while the encoder opens.
    pub(crate) fn open(
        source: &NativeVideoSource,
        settings: EncoderSettings,
        step: Arc<Mutex<StepDown>>,
        on_failed: Box<dyn Fn() + Send + Sync>,
        on_resize: Box<dyn Fn() + Send + Sync>,
    ) -> Result<GpuFeed, String> {
        let gate = Arc::new(Mutex::new(RateGate::new()));
        let encoder = GpuEncoder::open(
            settings,
            Box::new(SourceSink {
                codec: settings.codec,
                source: source.clone(),
                resolution: VideoResolution {
                    width: settings.width,
                    height: settings.height,
                },
                gate: gate.clone(),
                warned_unreadable: false,
            }),
        )?;
        Ok(GpuFeed {
            encoder,
            on_failed,
            reported: AtomicBool::new(false),
            gate,
            step,
            on_resize,
            source: source.clone(),
        })
    }

    pub(crate) fn name(&self) -> &str {
        self.encoder.name()
    }

    /// Whether the encoder takes a Wayland share's DMA-BUF whole: VAAPI's does,
    /// and NVENC's where its GL side opened; otherwise it reads memory.
    #[cfg(target_os = "linux")]
    pub(crate) fn takes_dmabuf(&self) -> bool {
        self.encoder.takes_gpu_picture()
    }

    /// Whether the encoder takes a Windows Graphics Capture picture on the GPU.
    #[cfg(target_os = "windows")]
    pub(crate) fn takes_gpu_picture(&self) -> bool {
        self.encoder.takes_gpu_picture()
    }

    /// What to call, from the encoder's thread, with the format and modifier
    /// of a DMA-BUF the GPU would not read.
    #[cfg(target_os = "linux")]
    pub(crate) fn on_import_failed(&self, told: Box<dyn Fn(u32, u64) + Send + Sync>) {
        self.encoder.on_import_failed(told);
    }

    /// Whether the encoder has failed, telling the session so the first time:
    /// [`send`](Self::send) asks, and a capture with no new picture to send.
    pub(crate) fn failed(&self) -> bool {
        if !self.encoder.failed() {
            return false;
        }
        if !self.reported.swap(true, Ordering::Relaxed) {
            (self.on_failed)();
        }
        true
    }

    /// What WebRTC last asked for, which one taking over starts from (raised
    /// to its floor, as this one's was).
    pub(crate) fn bitrate(&self) -> u32 {
        self.encoder.bitrate()
    }

    /// Hand the encoder one picture, already the target size in I420, still
    /// the native size in ARGB, or a DMA-BUF the encoder fits itself. Says
    /// whether the encoder took it: not when the rate gate left it out, nor
    /// once the encoder has failed, having told the session so the first
    /// time.
    pub(crate) fn send(&self, picture: Picture<'_>, target: Size, timestamp_us: i64) -> bool {
        if self.failed() {
            return false;
        }
        if !self.admits() {
            return false;
        }
        let picture = match picture {
            #[cfg(target_os = "linux")]
            Picture::DmaBuf(picture) => {
                self.encoder.submit_input(EncoderInput::DmaBuf(DmaBufFrame {
                    picture,
                    timestamp_us,
                }));
                return true;
            }
            #[cfg(target_os = "windows")]
            Picture::Wgc(picture) => {
                self.encoder.submit_input(EncoderInput::Wgc(WgcFrame {
                    picture,
                    timestamp_us,
                }));
                return true;
            }
            #[cfg(target_os = "macos")]
            Picture::Surface(picture) => {
                self.encoder
                    .submit_input(EncoderInput::Surface(SurfaceFrame {
                        picture,
                        timestamp_us,
                    }));
                return true;
            }
            picture => picture,
        };
        let width = target.width as usize;
        let height = target.height as usize;
        let mut data = self
            .encoder
            .buffer(Nv12Frame::len_for(target.width, target.height));
        let (y, uv) = data.split_at_mut(width * height);
        match picture {
            Picture::Packed {
                data: packed,
                stride,
                order,
            } => {
                let to_nv12 = match order {
                    ByteOrder::Bgrx => yuv_helper::argb_to_nv12,
                    ByteOrder::Rgbx => yuv_helper::abgr_to_nv12,
                };
                to_nv12(
                    packed,
                    stride,
                    y,
                    target.width,
                    uv,
                    target.width,
                    target.width as i32,
                    target.height as i32,
                )
            }
            Picture::I420(buffer) => {
                let (stride_y, stride_u, stride_v) = buffer.strides();
                let (src_y, src_u, src_v) = buffer.data();
                yuv_helper::i420_to_nv12(
                    src_y,
                    stride_y,
                    src_u,
                    stride_u,
                    src_v,
                    stride_v,
                    y,
                    target.width,
                    uv,
                    target.width,
                    target.width as i32,
                    target.height as i32,
                );
            }
            #[cfg(target_os = "linux")]
            Picture::DmaBuf(_) => unreachable!("sent whole above"),
            #[cfg(target_os = "windows")]
            Picture::Wgc(_) => unreachable!("sent whole above"),
            #[cfg(target_os = "macos")]
            Picture::Surface(_) => unreachable!("sent whole above"),
        }
        self.encoder.submit(Nv12Frame { data, timestamp_us });
        true
    }

    /// Whether the next picture may go to the encoder: one of those the
    /// share's step sends, with the encoder within WebRTC's target.
    fn admits(&self) -> bool {
        let now = Instant::now();
        let mut step = self.step.lock().unwrap();
        // Counted only once taken, so the encoder's rate follows the pictures
        // this step sends.
        if !step.takes(now) {
            return false;
        }
        self.encoder.note_offered();
        let target = self.encoder.bitrate();
        let mut gate = self.gate.lock().unwrap();
        if let Some(report) = gate.report(now) {
            let average_kb = if report.keyframes > 0 {
                report.keyframe_bytes / u64::from(report.keyframes) / 1000
            } else {
                0
            };
            log::info!(
                "screenshare: {} pictures came; left out {} ({} within 1 s of a keyframe) to \
                 keep {} within {target} bps, {} replaced waiting for it; keyframes: {}, \
                 {average_kb} KB average; the chain broke {} times before WebRTC's encoder",
                report.offered,
                report.left_out,
                report.left_out_after_keyframes,
                self.encoder.name(),
                self.encoder.take_replaced(),
                report.keyframes,
                self.source.take_chain_breaks(),
            );
        }
        let admitted = gate.admits(target, now);
        #[cfg(test)]
        let admitted = admitted
            && !(super::encoder::test_hooks::LEAVE_OUT_HALF.load(Ordering::Relaxed)
                && super::encoder::test_hooks::GATED
                    .fetch_add(1, Ordering::Relaxed)
                    .is_multiple_of(2));
        drop(gate);
        self.encoder.note_left_out(!admitted);
        let stepped = step.picture(admitted, target, now);
        drop(step);
        if let Some(Stepped { change, from, to }) = stepped {
            log::info!("screenshare: at {target} bps, stepping from {from} to {to}");
            if change == Change::Size {
                (self.on_resize)();
            }
        }
        admitted
    }
}

/// One captured picture, in whichever form it is when it reaches the target
/// size: or a Wayland share's DMA-BUF, sent to the encoder whole.
pub(crate) enum Picture<'a> {
    /// Four bytes a pixel, in `order`.
    Packed {
        data: &'a [u8],
        stride: u32,
        order: ByteOrder,
    },
    I420(&'a I420Buffer),
    /// Shared with the processing thread, which keeps the newest picture
    /// until a feed takes it.
    #[cfg(target_os = "linux")]
    DmaBuf(Arc<PwPicture>),
    /// Shared the same way, the picture still in the frame pool's texture.
    #[cfg(target_os = "windows")]
    Wgc(Arc<WgcPicture>),
    /// A Mac share's picture on ScreenCaptureKit's IOSurface, which
    /// VideoToolbox scales and converts on the GPU (`capture_sck.rs`).
    #[cfg(target_os = "macos")]
    Surface(Arc<SckPicture>),
}

/// The pre-encoded source, as the encoder sees it.
struct SourceSink {
    codec: GpuCodec,
    source: NativeVideoSource,
    resolution: VideoResolution,
    gate: Arc<Mutex<RateGate>>,
    /// Whether the log has been told this encoder's keyframes are lost to
    /// encrypted viewers ([`h264::idr_readable_when_encrypted`]); once is
    /// enough.
    warned_unreadable: bool,
}

/// Frames handed to LiveKit, for a test to set against what WebRTC says it
/// sent: the difference is frames WebRTC dropped on the way.
#[cfg(test)]
pub(crate) static DELIVERED: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

#[cfg(test)]
fn dump_for_test(payload: &[u8]) {
    use std::io::Write;
    static DUMP: Mutex<Option<Option<std::fs::File>>> = Mutex::new(None);
    let mut dump = DUMP.lock().unwrap();
    let file = dump.get_or_insert_with(|| {
        std::env::var_os("RIFT_DUMP_H264")
            .map(|path| std::fs::File::create(path).expect("the dump opens"))
    });
    if let Some(file) = file {
        file.write_all(payload).expect("the dump is written");
    }
}

/// What WebRTC wants of a pre-encoded source. A keyframe to mend the chain
/// is asked for with a plain request beside it, and both are taken, so the
/// plain one is not heard again as a viewer's.
pub(crate) fn keyframe_wanted(source: &NativeVideoSource) -> KeyframeWanted {
    let mend = source.take_chain_repair_request();
    let asked = source.take_keyframe_request();
    if mend {
        KeyframeWanted::Mend
    } else if asked {
        KeyframeWanted::Viewer
    } else {
        KeyframeWanted::No
    }
}

impl EncodedSink for SourceSink {
    fn deliver(&mut self, frame: Encoded<'_>) {
        #[cfg(test)]
        DELIVERED.fetch_add(1, Ordering::Relaxed);
        // RIFT_DUMP_H264 in a test: the stream, for a colour or tear check.
        #[cfg(test)]
        dump_for_test(frame.payload);
        // So the receiver authenticates the same bytes the sender encrypted,
        // and can find a keyframe's PPS.
        let rewritten = match self.codec {
            GpuCodec::H264 => h264::for_encryption(frame.payload),
            GpuCodec::H265 => h264::with_long_start_codes(frame.payload),
        };
        let payload = rewritten.as_deref().unwrap_or(frame.payload);
        if self.codec == GpuCodec::H264
            && frame.keyframe
            && !self.warned_unreadable
            && !h264::idr_readable_when_encrypted(payload)
        {
            log::warn!(
                "screenshare: this encoder's keyframes put the slice's PPS id past what \
                 encryption leaves readable, and could not be rewritten; encrypted viewers \
                 will drop about half of them"
            );
            self.warned_unreadable = true;
        }
        self.gate
            .lock()
            .unwrap()
            .spent(frame.payload.len(), frame.keyframe, Instant::now());
        self.source.capture_encoded_frame(&EncodedVideoFrame {
            codec: match self.codec {
                GpuCodec::H264 => EncodedVideoCodec::H264,
                GpuCodec::H265 => EncodedVideoCodec::H265,
            },
            payload,
            timestamp_us: frame.timestamp_us,
            frame_type: if frame.keyframe {
                EncodedFrameType::Key
            } else {
                EncodedFrameType::Delta
            },
            resolution: self.resolution.clone(),
            frame_metadata: None,
        });
    }

    fn keyframe_wanted(&mut self) -> KeyframeWanted {
        keyframe_wanted(&self.source)
    }

    fn bitrate_wanted(&mut self) -> Option<u64> {
        self.source
            .take_rate_control_request()
            .map(|request| request.target_bitrate_bps)
    }
}
