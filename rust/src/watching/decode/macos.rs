//! The Mac: Rift has no GPU decoder of its own here, because libwebrtc's is
//! the GPU's. LiveKit's libwebrtc decodes H264 and H265 with VideoToolbox
//! (its default decoder factory, which the Mac build carries both into), into
//! pixel buffers the runner hands Flutter as they are (`watching::decoded`).
//! So nothing goes the pass-through way, and the GPU types below have no
//! values.

use super::super::frames::{Picture, WatchPlanes};
use super::Codec;
use std::convert::Infallible;

pub(super) fn device() -> Result<Gpu, String> {
    Err("H264 and H265 on the GPU, with VideoToolbox".to_string())
}

/// `CMVideoCodecType`s, as `CMFormatDescription.h` spells them.
const AVC1: u32 = u32::from_be_bytes(*b"avc1");
const HVC1: u32 = u32::from_be_bytes(*b"hvc1");

#[link(name = "VideoToolbox", kind = "framework")]
unsafe extern "C" {
    fn VTIsHardwareDecodeSupported(codec: u32) -> u8;
}

/// Whether VideoToolbox decodes `codec` on this Mac's hardware: H264 and H265
/// on every Apple Silicon Mac, asked rather than assumed.
pub(super) fn libwebrtc_plays_on_gpu(codec: Codec) -> bool {
    let codec = match codec {
        Codec::H264 => AVC1,
        Codec::H265 => HVC1,
        Codec::Vp8 | Codec::Vp9 => return false,
    };
    // SAFETY: a plain query with no pointers.
    unsafe { VTIsHardwareDecodeSupported(codec) != 0 }
}

#[derive(Debug)]
pub(crate) enum Gpu {}

impl Gpu {
    pub(crate) fn drawn_by_runner(&self) -> bool {
        match *self {}
    }
}

impl Gpu {
    pub(crate) fn decodes(&self, _codec: Codec) -> Option<bool> {
        match *self {}
    }
}

impl std::fmt::Display for Gpu {
    fn fmt(&self, _: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match *self {}
    }
}

pub(crate) struct Decoder(Infallible);

// Named by the decoding loop, which no decoder here reaches.
#[allow(dead_code)]
pub(crate) enum DecodeError {
    NoGpuDecoder,
    Failed(i32),
}

impl Decoder {
    pub(crate) fn open(_codec: Codec, _gpu: &Gpu) -> Result<Decoder, String> {
        Err("no GPU decoder on this system".to_string())
    }

    pub(crate) fn driver(&self) -> String {
        match self.0 {}
    }

    pub(crate) fn decode(&mut self, _: &[u8], _: i64) -> Result<Vec<Decoded>, DecodeError> {
        match self.0 {}
    }

    pub(crate) fn device_lost(&self) -> bool {
        match self.0 {}
    }
}

pub(crate) enum Decoded {}

impl Decoded {
    pub(crate) fn size(&self) -> (u32, u32) {
        match *self {}
    }
}

impl Picture for Decoded {
    fn planes(&self) -> WatchPlanes {
        match *self {}
    }
}
