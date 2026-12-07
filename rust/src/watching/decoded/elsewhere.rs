//! What libwebrtc decoded, as the runner draws it: three I420 planes in
//! memory. For libwebrtc's own decoders that is the decoder's buffer itself,
//! not a copy: ToI420 on an I420 buffer answers the buffer.
use livekit::webrtc::prelude::{BoxVideoBuffer, I420Buffer};

pub(crate) fn picture(buffer: BoxVideoBuffer) -> I420Buffer {
    buffer.to_i420()
}
