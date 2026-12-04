//! What libwebrtc decoded, as the Mac runner draws it. VideoToolbox (H264,
//! H265) decodes into an IOSurface-backed pixel buffer, which goes to the
//! runner as it is and to Flutter on the GPU; made into I420 it would be read
//! back and copied on the CPU. libvpx and dav1d (VP8, VP9, AV1) decode into
//! I420 in memory, which the runner copies into a pixel buffer of its own.
use super::frames::{Picture, WatchPlanes};
use super::pixel_buffer::PixelBuffer;
use livekit::webrtc::prelude::{BoxVideoBuffer, I420Buffer};

pub(crate) enum Decoded {
    InPixelBuffer(PixelBuffer),
    InMemory(I420Buffer),
}

impl Picture for Decoded {
    fn planes(&self) -> WatchPlanes {
        match self {
            Decoded::InPixelBuffer(buffer) => buffer.planes(),
            Decoded::InMemory(buffer) => buffer.planes(),
        }
    }
}

/// In a pool of its own: libwebrtc answers both the pixel buffer and the I420
/// copy through Objective-C objects it autoreleases, and without a pool to
/// drain each picture's stayed alive, IOSurface and all (`autorelease`).
pub(crate) fn picture(buffer: BoxVideoBuffer) -> Decoded {
    crate::autorelease::pooled(|| {
        // SAFETY: the native buffer answers its own pixel buffer, alive while
        // it is, or null; retained here, it outlives it and the pool.
        let held = buffer
            .as_native()
            .and_then(|native| unsafe { PixelBuffer::retain(native.get_cv_pixel_buffer()) });
        match held {
            Some(pixels) => Decoded::InPixelBuffer(pixels),
            None => Decoded::InMemory(buffer.to_i420()),
        }
    })
}
