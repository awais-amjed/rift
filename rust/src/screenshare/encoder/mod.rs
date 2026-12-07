//! Encoding the shared picture ourselves, on the GPU, where LiveKit's own
//! encoders would spend the CPU a game needs (`ARCHITECTURE.md`, "Encoding a
//! share on the GPU").
//!
//! Through FFmpeg (`ffmpeg.rs`) on Windows and Linux. On Windows, where
//! LiveKit has no hardware encoder, its NVENC, Quick Sync and AMF encoders on
//! NVIDIA's, Intel's and AMD's GPUs. On Linux its NVENC on NVIDIA's, since
//! LiveKit's own NVENC carries code the GPL client cannot, and its VAAPI
//! encoder on Intel's and AMD's, since LiveKit's own VAAPI encoder stalls. On
//! the Mac through VideoToolbox (`videotoolbox.rs`), whose pictures reach it
//! on the GPU from ScreenCaptureKit. H264 is only ever encoded by the GPU,
//! never by Rift itself, and so is H265 where the GPU has an encoder for it.
#![cfg_attr(not(gpu_encoder), allow(dead_code))]
#[cfg(any(target_os = "linux", target_os = "windows"))]
pub(crate) mod ffmpeg;
#[cfg(gpu_encoder)]
mod frame_rate;
#[cfg(target_os = "linux")]
pub(crate) mod gpu_choice;
pub(crate) mod h264;
pub(crate) mod h265;
#[cfg(gpu_encoder)]
mod key_pacing;
#[cfg(gpu_encoder)]
mod timings;
#[cfg(target_os = "macos")]
mod videotoolbox;
#[cfg(any(target_os = "macos", test))]
pub(crate) mod vt_stream;
#[cfg(gpu_encoder)]
mod worker;
#[cfg(target_os = "windows")]
pub(crate) use ffmpeg::takes_textures;
#[cfg(target_os = "linux")]
pub(crate) use ffmpeg::{dmabuf_target, library, symbol};
#[cfg(target_os = "linux")]
pub(crate) use gpu_choice::DmabufTarget;
#[cfg(gpu_encoder)]
pub(crate) use worker::GpuEncoder;

#[cfg(target_os = "windows")]
use super::capture_wgc::WgcPicture;
#[cfg(target_os = "macos")]
use super::mac_share::SckPicture;
#[cfg(target_os = "linux")]
use super::pw_stream::PwPicture;
use super::resolution::Size;
use crate::api::screenshare::types::VideoCodec;
#[cfg(gpu_encoder)]
use std::sync::Arc;

/// What the GPU encoder can be asked to make.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum GpuCodec {
    H264,
    H265,
}

impl GpuCodec {
    /// The GPU codec for a share's codec, if the GPU is what makes it. VP8
    /// and VP9 stay with libwebrtc's encoders on the CPU.
    pub(crate) fn for_share(codec: VideoCodec) -> Option<GpuCodec> {
        match codec {
            VideoCodec::H264 => Some(GpuCodec::H264),
            VideoCodec::H265 => Some(GpuCodec::H265),
            VideoCodec::VP8 | VideoCodec::VP9 => None,
        }
    }
}

impl std::fmt::Display for GpuCodec {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            GpuCodec::H264 => "H264",
            GpuCodec::H265 => "H265",
        })
    }
}

/// The codecs this computer's GPU can make a share in: each where FFmpeg opens
/// one of its GPU encoders (`ffmpeg::opens`, asked once), or on the Mac
/// VideoToolbox its hardware one (`videotoolbox::opens`). Without one LiveKit
/// would make H264 with OpenH264 on the CPU, which Rift never does. H265 is
/// only asked of the GPU that makes the H264, so it needs that too.
pub(crate) fn gpu_codecs() -> Vec<VideoCodec> {
    if !encodes_itself(GpuCodec::H264) {
        return Vec::new();
    }
    let mut codecs = vec![VideoCodec::H264];
    if encodes_itself(GpuCodec::H265) {
        codecs.push(VideoCodec::H265);
    }
    codecs
}

/// Whether a share in `codec` is encoded by Rift's own GPU encoder here:
/// where FFmpeg opens one, asked once, or on the Mac VideoToolbox.
///
/// H265 also needs watched shares to decode on the GPU, though sending decodes
/// nothing. The server settles a connection's codecs from its first video
/// section, a receiving one, and on Linux and Windows only the pass-through
/// decoder lists H265 there. Without it the track goes out as VP8 and nobody
/// sees a picture (under X11, Nov 7 2026). The Mac's libwebrtc decodes H265
/// itself (`RTCVideoDecoderH265`, the LK build is made with `rtc_use_h265`),
/// so its receiving section lists H265 either way (a Windows PC's H265 share
/// watched on the Mac, Dec 4 2026).
pub(crate) fn encodes_itself(codec: GpuCodec) -> bool {
    #[cfg(any(target_os = "linux", target_os = "windows"))]
    {
        ffmpeg::opens(codec)
            && (codec != GpuCodec::H265 || crate::watching::decode::gpu().is_some())
    }
    #[cfg(target_os = "macos")]
    {
        videotoolbox::opens(codec)
    }
}

#[cfg(gpu_encoder)]
impl GpuEncoder {
    /// Open this system's encoder for these settings, FFmpeg's first that
    /// opened (`ffmpeg::opens`) or VideoToolbox's, and start feeding `sink`.
    pub(crate) fn open(
        settings: EncoderSettings,
        sink: Box<dyn EncodedSink>,
    ) -> Result<GpuEncoder, String> {
        log::info!(
            "encoder: {:?} at {}x{}, {}",
            settings.codec,
            settings.width,
            settings.height,
            match (settings.codec, settings.h264_high) {
                (GpuCodec::H265, _) => "H265 in Main",
                (GpuCodec::H264, true) => "H264 in High",
                (GpuCodec::H264, false) => "H264 in baseline",
            }
        );
        #[cfg(any(target_os = "linux", target_os = "windows"))]
        return GpuEncoder::start(settings, sink, ffmpeg::open);
        #[cfg(target_os = "macos")]
        return GpuEncoder::start(settings, sink, videotoolbox::open);
    }
}

/// Ways for a test to make the GPU misbehave: be absent, or stop working
/// after so many pictures. Process-wide, like the share itself.
#[cfg(test)]
pub(crate) mod test_hooks {
    use std::sync::atomic::{AtomicBool, AtomicU32};

    pub(crate) static NO_GPU: AtomicBool = AtomicBool::new(false);
    /// 0 is never.
    pub(crate) static FAIL_AFTER: AtomicU32 = AtomicU32::new(0);
    /// The next repeat of a still picture fails, as on a GPU that is gone.
    pub(crate) static FAIL_REPEAT: AtomicBool = AtomicBool::new(false);
    /// The encoder stays at the share's cap whatever WebRTC asks for, as one
    /// that overshoots does (`worker.rs`).
    pub(crate) static IGNORE_RATE: AtomicBool = AtomicBool::new(false);
    /// The rate WebRTC last had the encoder take, in bits a second.
    pub(crate) static LAST_RATE: AtomicU32 = AtomicU32::new(0);
    /// The rate gate leaves out every other picture, as on a link that
    /// cannot carry the share (`gpu_feed.rs`).
    pub(crate) static LEAVE_OUT_HALF: AtomicBool = AtomicBool::new(false);
    pub(crate) static GATED: AtomicU32 = AtomicU32::new(0);
    /// Encoder sessions open now, and the most there have been at once.
    pub(crate) static OPEN: AtomicU32 = AtomicU32::new(0);
    pub(crate) static MOST_OPEN: AtomicU32 = AtomicU32::new(0);
}

/// The largest picture a hardware H264 encoder is sure to take: H264 level
/// 5.1's largest frame. AMD's (RX 9070 XT, Oct 5 2026) opened anything up to
/// 4096 wide and nothing wider, so a 5120x1440 screen shared at 2K or 4K went
/// out as VP9 on the CPU, at 178% of a core against 52% on the GPU. A share
/// bigger than this is scaled down to fit and stays on the GPU.
pub(crate) const MAX_SIZE: Size = Size {
    width: 4096,
    height: 2304,
};

/// The parameter sets kept for a share, in its codec's own form: a keyframe an
/// encoder sends without them gets the last ones put back in front, since a
/// viewer can only start from one that has them.
#[cfg(gpu_encoder)]
pub(super) enum Parameters {
    H264(h264::ParameterSets),
    H265(h265::ParameterSets),
}

#[cfg(gpu_encoder)]
impl Parameters {
    pub(super) fn for_codec(codec: GpuCodec) -> Parameters {
        match codec {
            GpuCodec::H264 => Parameters::H264(h264::ParameterSets::default()),
            GpuCodec::H265 => Parameters::H265(h265::ParameterSets::default()),
        }
    }

    pub(super) fn is_keyframe(&self, payload: &[u8]) -> bool {
        match self {
            Parameters::H264(_) => h264::is_idr(payload),
            Parameters::H265(_) => h265::is_keyframe(payload),
        }
    }

    pub(super) fn complete(&mut self, payload: Vec<u8>) -> Vec<u8> {
        match self {
            Parameters::H264(sets) => sets.complete(payload),
            Parameters::H265(sets) => sets.complete(payload),
        }
    }
}

/// The lowest bitrate the encoder is held to, whatever the connection asks
/// for: below this a 1080p picture is mush, and WebRTC's estimate climbs back
/// faster from a picture than from nothing. The encoder's alone: the rate gate
/// still holds the share to what WebRTC asked, so on a link under this fewer
/// pictures go out, each worth the floor's share. A gate held to the floor too
/// sent five times what a 100 kbps link could carry, the picture a second
/// late and half of it lost (Nov 20 2026, `CALLS.md`).
const MIN_BITRATE_BPS: u32 = 150_000;

/// Whether a GPU share's H264 goes out in High profile. Off from Oct 29 to
/// Nov 7 2026, while every desktop viewer decoded on the CPU and paid 33 to
/// 50% more for it; on again now that viewers decode on the GPU, where it
/// costs them about nothing (CALLS.md, "H264 in High profile").
pub(crate) const SEND_H264_HIGH: bool = true;

/// What the encoder is opened for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct EncoderSettings {
    pub codec: GpuCodec,
    pub width: u32,
    pub height: u32,
    pub fps: u32,
    /// The share's own cap; WebRTC's requests move the rate below it.
    pub max_bitrate_bps: u32,
    /// Where the rate starts until WebRTC first asks for one.
    pub start_bitrate_bps: u32,
    /// H264's High profile rather than constrained baseline. The track is
    /// published asking for the same (`track::publish_video_track`).
    pub h264_high: bool,
    /// Whether GPU capture is on for this share, which NVENC's GL side needs
    /// (`gpu_choice::encoder_device`).
    pub gpu_capture: bool,
}

/// A picture to encode: `width * height` bytes of Y, then the interleaved U
/// and V at half size (NV12, the layout hardware encoders take), tightly
/// packed.
pub(crate) struct Nv12Frame {
    pub data: Vec<u8>,
    /// When it was captured, in microseconds: carried through the encoder so
    /// the viewer's clock follows the capture, not the encoder's latency.
    pub timestamp_us: i64,
}

impl Nv12Frame {
    pub(crate) fn len_for(width: u32, height: u32) -> usize {
        width as usize * height as usize * 3 / 2
    }

    /// Whether it is a whole picture of `width` by `height`: the encoder
    /// reads that many bytes from it, and is handed no length to check.
    pub(crate) fn fits(&self, width: u32, height: u32) -> bool {
        self.data.len() == Self::len_for(width, height)
    }
}

/// A Wayland share's picture still on the GPU, as the compositor's DMA-BUF.
/// The encoder crops, turns, scales and places it there (`ffenc.h`), and
/// the buffer goes back to PipeWire once the GPU has copied it and the
/// processing thread has a newer picture (`capture_pw::process`).
#[cfg(target_os = "linux")]
pub(crate) struct DmaBufFrame {
    pub picture: Arc<PwPicture>,
    /// On the same clock as an [`Nv12Frame`]'s.
    pub timestamp_us: i64,
}

/// A Windows share's picture still on the GPU, in the frame pool's texture. The
/// encoder scales and places it there (`ffenc.h`), and the buffer goes back once
/// a newer picture has come (`capture_wgc::process`).
#[cfg(target_os = "windows")]
pub(crate) struct WgcFrame {
    pub picture: Arc<WgcPicture>,
    /// On the same clock as an [`Nv12Frame`]'s.
    pub timestamp_us: i64,
}

/// A Mac share's picture still on the GPU, ScreenCaptureKit's IOSurface. The
/// encoder scales and converts it there (`vt_encoder.c`), and the buffer goes
/// back to the stream once a newer picture has come (`capture_sck.rs`).
#[cfg(target_os = "macos")]
pub(crate) struct SurfaceFrame {
    pub picture: Arc<SckPicture>,
    /// On the same clock as an [`Nv12Frame`]'s.
    pub timestamp_us: i64,
}

/// What the encoder is handed: a picture in memory, or one on the GPU.
pub(crate) enum EncoderInput {
    Nv12(Nv12Frame),
    #[cfg(target_os = "linux")]
    DmaBuf(DmaBufFrame),
    #[cfg(target_os = "windows")]
    Wgc(WgcFrame),
    #[cfg(target_os = "macos")]
    Surface(SurfaceFrame),
}

impl EncoderInput {
    pub(crate) fn timestamp_us(&self) -> i64 {
        match self {
            EncoderInput::Nv12(frame) => frame.timestamp_us,
            #[cfg(target_os = "linux")]
            EncoderInput::DmaBuf(frame) => frame.timestamp_us,
            #[cfg(target_os = "windows")]
            EncoderInput::Wgc(frame) => frame.timestamp_us,
            #[cfg(target_os = "macos")]
            EncoderInput::Surface(frame) => frame.timestamp_us,
        }
    }

    pub(crate) fn set_timestamp_us(&mut self, timestamp_us: i64) {
        match self {
            EncoderInput::Nv12(frame) => frame.timestamp_us = timestamp_us,
            #[cfg(target_os = "linux")]
            EncoderInput::DmaBuf(frame) => frame.timestamp_us = timestamp_us,
            #[cfg(target_os = "windows")]
            EncoderInput::Wgc(frame) => frame.timestamp_us = timestamp_us,
            #[cfg(target_os = "macos")]
            EncoderInput::Surface(frame) => frame.timestamp_us = timestamp_us,
        }
    }
}

/// One frame out of the encoder: an H264 or H265 access unit in Annex B.
pub(crate) struct Encoded<'a> {
    pub payload: &'a [u8],
    pub timestamp_us: i64,
    pub keyframe: bool,
}

/// Whether WebRTC wants a keyframe, and why.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum KeyframeWanted {
    No,
    /// A viewer needs a picture it can start from: one joined, or lost
    /// packets. It may wait a little ([`key_pacing::VIEWER_KEY_EVERY`]).
    Viewer,
    /// The pass-through encoder is holding every frame until a keyframe, a
    /// frame having never reached it: no viewer gets a picture until then.
    Mend,
}

/// Where encoded frames go, and where WebRTC's requests come from. In a share
/// this is the pre-encoded video source; in a test, a recorder.
pub(crate) trait EncodedSink: Send + 'static {
    fn deliver(&mut self, frame: Encoded<'_>);
    fn keyframe_wanted(&mut self) -> KeyframeWanted;
    /// What the connection can carry now, when WebRTC's estimate has moved.
    fn bitrate_wanted(&mut self) -> Option<u64>;
}

/// The rate to give the encoder for what WebRTC asked: never above the
/// share's cap, never below [`MIN_BITRATE_BPS`].
pub(crate) fn clamp_bitrate(requested_bps: u64, max_bps: u32) -> u32 {
    let floor = MIN_BITRATE_BPS.min(max_bps);
    requested_bps.clamp(u64::from(floor), u64::from(max_bps)) as u32
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_bitrate_follows_the_request_inside_the_cap() {
        assert_eq!(clamp_bitrate(4_000_000, 10_000_000), 4_000_000);
        assert_eq!(clamp_bitrate(40_000_000, 10_000_000), 10_000_000);
        assert_eq!(clamp_bitrate(0, 10_000_000), MIN_BITRATE_BPS);
    }

    #[test]
    fn a_cap_under_the_floor_wins() {
        assert_eq!(clamp_bitrate(0, 100_000), 100_000);
    }

    #[test]
    fn an_nv12_picture_is_one_and_a_half_bytes_a_pixel() {
        assert_eq!(Nv12Frame::len_for(1920, 1080), 3_110_400);
    }

    #[test]
    fn only_a_whole_picture_fits() {
        let frame = |len| Nv12Frame {
            data: vec![0; len],
            timestamp_us: 0,
        };
        assert!(frame(3_110_400).fits(1920, 1080));
        assert!(!frame(3_110_399).fits(1920, 1080));
        assert!(!frame(3_110_400).fits(2560, 1440));
    }
}
