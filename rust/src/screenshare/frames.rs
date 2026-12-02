//! The processing thread: ARGB to I420, scale to the target size, hand to
//! LiveKit. Kept off the capture thread so a slow conversion delays frames
//! rather than the capture clock.
use super::capture::{Feed, VideoSlot};
#[cfg(gpu_encoder)]
use super::gpu_feed::Picture;
use super::latest::Taker;
use super::pixels::{copy_plane, ByteOrder};
use super::resolution::{letterbox, Size};
use livekit::webrtc::desktop_capturer::DesktopFrame;
use livekit::webrtc::native::yuv_helper;
use livekit::webrtc::prelude::{I420Buffer, VideoBuffer, VideoFrame, VideoRotation};
use std::thread::{self, JoinHandle};

/// A `DesktopFrame` on its way to another thread.
///
/// libwebrtc marks the frame `!Send` because it holds a raw pointer to the
/// C++ buffer, not because the buffer is thread-affine. The capture thread
/// hands each frame over and never touches it again, so one thread of ours
/// reads it. It is not always this frame's alone, though: Wayland's capturer
/// hands out a share of the newest of its two buffers
/// (`SharedScreenCastStream::CaptureFrame`) and writes the next picture
/// into the older one whether or not it is still shared. A conversion more
/// than two of the compositor's pictures behind could read a torn one; at
/// about 2 ms for 1080p it is far from that.
pub(crate) struct SendableFrame(pub DesktopFrame);
unsafe impl Send for SendableFrame {}

pub(crate) fn spawn_processing(
    frame_rx: Taker<SendableFrame>,
    source_slot: VideoSlot,
) -> JoinHandle<()> {
    thread::Builder::new()
        .name("share-frames".to_string())
        .spawn(move || {
            super::priority::raise_this_thread();
            run(frame_rx, source_slot)
        })
        .expect("no processing thread")
}

fn run(frame_rx: Taker<SendableFrame>, source_slot: VideoSlot) {
    let mut converter = Converter::new();
    while let Some(SendableFrame(frame)) = frame_rx.take() {
        let size = Size {
            width: frame.width() as u32,
            height: frame.height() as u32,
        };
        // Asked on every frame, because the session swaps in a new source
        // when the size is changed mid-share. One uncontended lock a frame.
        let Some((feed, target)) = source_slot.feed(size) else {
            continue;
        };
        converter.send(
            frame.data(),
            frame.stride(),
            ByteOrder::Bgrx,
            size,
            feed,
            target,
        );
    }
}

/// A picture in memory on its way to its feed: libwebrtc's capture, a
/// Wayland share's memory buffer (`capture_pw.rs`), or a Mac share's
/// IOSurface read for a raw feed (`capture_sck.rs`).
pub(crate) struct Converter {
    /// Reused across frames; reallocated when the capture size changes, or
    /// once libwebrtc was handed it ([`lent`](Self::lent)).
    native: VideoFrame<I420Buffer>,
    /// `native`'s buffer went to libwebrtc as it is. libwebrtc keeps it and
    /// encodes it later on a thread of its own, so the next picture written
    /// into it could be encoded half over the last one: written into a new
    /// buffer instead. Sent again unchanged, it may go again.
    lent: bool,
    /// The size of the picture `native` holds, while it is the last one
    /// converted, so it can be sent again ([`send_kept`](Self::send_kept)).
    kept: Option<Size>,
}

impl Converter {
    pub(crate) fn new() -> Self {
        // `VideoFrame::new` rather than a struct literal: libwebrtc keeps
        // adding fields to this (0.3.48 added `frame_metadata`), and a
        // literal has to be edited for every one of them.
        Self {
            native: VideoFrame::new(VideoRotation::VideoRotation0, I420Buffer::new(2, 2)),
            kept: None,
            lent: false,
        }
    }

    /// Hands `feed` a picture of `size` in rows of four bytes a pixel in
    /// `order`, `stride` bytes apart, as a picture of `target`'s size. Says
    /// whether the feed took it: a GPU feed's rate gate can leave it out.
    pub(crate) fn send(
        &mut self,
        data: &[u8],
        stride: u32,
        order: ByteOrder,
        size: Size,
        feed: Feed,
        target: Size,
    ) -> bool {
        // The GPU encoder takes NV12, straight from the capture when it is
        // already the target size.
        #[cfg(gpu_encoder)]
        if let Feed::Gpu(gpu) = &feed {
            if target == size {
                self.kept = None;
                return gpu.send(
                    Picture::Packed {
                        data,
                        stride,
                        order,
                    },
                    target,
                    now_us(),
                );
            }
        }
        self.keep(data, stride, order, size);
        self.deliver(size, feed, target)
    }

    /// Converts a picture as [`send`](Self::send) would, for a feed not
    /// there yet: [`send_kept`](Self::send_kept) sends it once there is one.
    pub(crate) fn keep(&mut self, data: &[u8], stride: u32, order: ByteOrder, size: Size) {
        let native = &mut self.native;
        if !writable(&native.buffer, size, self.lent) {
            native.buffer = I420Buffer::new(size.width, size.height);
            self.lent = false;
        }
        let (stride_y, stride_u, stride_v) = native.buffer.strides();
        let (y, u, v) = native.buffer.data_mut();
        let to_i420 = match order {
            ByteOrder::Bgrx => yuv_helper::argb_to_i420,
            ByteOrder::Rgbx => yuv_helper::abgr_to_i420,
        };
        to_i420(
            data,
            stride,
            y,
            stride_y,
            u,
            stride_u,
            v,
            stride_v,
            size.width as i32,
            size.height as i32,
        );
        self.kept = Some(size);
    }

    /// The size of the picture kept to send again, if there is one.
    // Only a share on Rift's Wayland or Mac stream repeats a picture
    // (`capture_pw.rs`, `capture_sck.rs`).
    #[cfg_attr(not(any(target_os = "linux", target_os = "macos")), allow(dead_code))]
    pub(crate) fn kept(&self) -> Option<Size> {
        self.kept
    }

    /// No picture is kept: a newer one went to the feed another way.
    // Only a share on Rift's Wayland or Mac stream repeats a picture
    // (`capture_pw.rs`, `capture_sck.rs`).
    #[cfg_attr(not(any(target_os = "linux", target_os = "macos")), allow(dead_code))]
    pub(crate) fn forget(&mut self) {
        self.kept = None;
    }

    /// Sends the last picture converted again; false with none kept.
    // Only a share on Rift's Wayland or Mac stream repeats a picture
    // (`capture_pw.rs`, `capture_sck.rs`).
    #[cfg_attr(not(any(target_os = "linux", target_os = "macos")), allow(dead_code))]
    pub(crate) fn send_kept(&mut self, feed: Feed, target: Size) -> bool {
        let Some(size) = self.kept else {
            return false;
        };
        self.deliver(size, feed, target);
        true
    }

    /// Hands `feed` the picture in `native`, captured at `size`, and says
    /// whether it took it.
    fn deliver(&mut self, size: Size, feed: Feed, target: Size) -> bool {
        let native = &mut self.native;
        // `scale` allocates a fresh buffer every call (about 3 MB at 1080p)
        // and libwebrtc exposes no scale-into variant, so skip it whenever
        // the capture is already the target size.
        match feed {
            Feed::Raw(source) if target == size => {
                source.capture_frame(native);
                self.lent = true;
                true
            }
            Feed::Raw(source) => {
                let scaled = VideoFrame::new(
                    VideoRotation::VideoRotation0,
                    fit(&mut native.buffer, size, target),
                );
                source.capture_frame(&scaled);
                true
            }
            #[cfg(gpu_encoder)]
            Feed::Gpu(gpu) => {
                let scaled = fit(&mut native.buffer, size, target);
                gpu.send(Picture::I420(&scaled), target, now_us())
            }
        }
    }
}

/// Whether a picture of `size` may be written into `buffer`: not one of
/// another size, nor one libwebrtc holds ([`Converter::lent`]).
fn writable(buffer: &I420Buffer, size: Size, lent: bool) -> bool {
    !lent && buffer.width() == size.width && buffer.height() == size.height
}

/// `frame`, captured at `size`, as a picture of `target`'s size: scaled to
/// fill it, or, once its shape no longer matches — a shared window resized
/// mid-share — scaled to fit and centred on black, so the viewer sees it
/// with bars rather than stretched.
///
/// A new buffer each time, as `scale` already makes: LiveKit holds on to
/// the one it is handed rather than copying it.
fn fit(frame: &mut I420Buffer, size: Size, target: Size) -> I420Buffer {
    let Some(rect) = letterbox(size, target) else {
        return frame.scale(target.width as i32, target.height as i32);
    };
    let scaled = frame.scale(rect.width as i32, rect.height as i32);
    let mut canvas = I420Buffer::new_black(target.width, target.height);
    let (from_y, from_u, from_v) = scaled.strides();
    let (to_y, to_u, to_v) = canvas.strides();
    let (src_y, src_u, src_v) = scaled.data();
    let (dst_y, dst_u, dst_v) = canvas.data_mut();
    let (x, y) = (rect.x as usize, rect.y as usize);
    let (width, height) = (rect.width as usize, rect.height as usize);
    copy_plane(
        src_y,
        from_y as usize,
        dst_y,
        to_y as usize,
        (x, y),
        (width, height),
    );
    let half = ((x / 2, y / 2), (width / 2, height / 2));
    copy_plane(src_u, from_u as usize, dst_u, to_u as usize, half.0, half.1);
    copy_plane(src_v, from_v as usize, dst_v, to_v as usize, half.0, half.1);
    canvas
}

/// The capture time an encoded frame carries: the wall clock, as libwebrtc
/// stamps a raw frame that comes without one.
#[cfg(gpu_encoder)]
pub(crate) fn now_us() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |since| since.as_micros() as i64)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A flat picture: every luma sample 200, every chroma sample 90.
    fn flat(width: u32, height: u32) -> I420Buffer {
        let mut buffer = I420Buffer::new(width, height);
        let (y, u, v) = buffer.data_mut();
        y.fill(200);
        u.fill(90);
        v.fill(90);
        buffer
    }

    fn luma(buffer: &I420Buffer, x: u32, y: u32) -> u8 {
        let (stride, _, _) = buffer.strides();
        buffer.data().0[(y * stride + x) as usize]
    }

    fn chroma(buffer: &I420Buffer, x: u32, y: u32) -> u8 {
        let (_, stride, _) = buffer.strides();
        buffer.data().1[(y / 2 * stride + x / 2) as usize]
    }

    #[test]
    fn a_frame_of_the_published_shape_fills_the_picture() {
        let target = Size {
            width: 640,
            height: 360,
        };
        let fitted = fit(
            &mut flat(1280, 720),
            Size {
                width: 1280,
                height: 720,
            },
            target,
        );
        assert_eq!((fitted.width(), fitted.height()), (640, 360));
        assert_eq!(luma(&fitted, 0, 180), 200);
        assert_eq!(luma(&fitted, 639, 180), 200);
    }

    #[test]
    fn a_narrower_window_is_centred_between_black_bars() {
        // 400x300 at 360 rows is 480 wide: bars of 80 either side.
        let fitted = fit(
            &mut flat(400, 300),
            Size {
                width: 400,
                height: 300,
            },
            Size {
                width: 640,
                height: 360,
            },
        );
        assert_eq!((fitted.width(), fitted.height()), (640, 360));
        for x in [0, 79, 560, 639] {
            assert_eq!(luma(&fitted, x, 180), 0, "luma at x={x}");
            assert_eq!(chroma(&fitted, x, 180), 128, "chroma at x={x}");
        }
        for x in [80, 320, 559] {
            assert_eq!(luma(&fitted, x, 180), 200, "luma at x={x}");
            assert_eq!(chroma(&fitted, x, 180), 90, "chroma at x={x}");
        }
        assert_eq!(luma(&fitted, 320, 0), 200);
        assert_eq!(luma(&fitted, 320, 359), 200);
    }

    /// A buffer handed to libwebrtc is never written again: it encodes it
    /// later, and the next picture would land in it half way.
    #[test]
    fn a_picture_handed_to_libwebrtc_is_not_written_over() {
        let size = Size {
            width: 4,
            height: 2,
        };
        let buffer = I420Buffer::new(4, 2);
        assert!(writable(&buffer, size, false));
        assert!(!writable(&buffer, size, true));
        assert!(!writable(
            &buffer,
            Size {
                width: 8,
                height: 2
            },
            false
        ));

        let mut converter = Converter::new();
        converter.keep(&[0u8; 32], 16, ByteOrder::Bgrx, size);
        converter.lent = true;
        converter.keep(&[255u8; 32], 16, ByteOrder::Bgrx, size);
        assert!(!converter.lent, "a new buffer, free to write");
        assert_eq!(converter.kept(), Some(size));
    }

    /// Red in either byte order is the same red once converted: a
    /// compositor sharing memory red first is not sent with red and blue
    /// swapped.
    #[test]
    fn both_byte_orders_convert_to_the_same_colour() {
        let size = Size {
            width: 4,
            height: 2,
        };
        let planes = |pixel: [u8; 4], order| {
            let mut converter = Converter::new();
            converter.keep(&pixel.repeat(8), 16, order, size);
            let (y, u, v) = converter.native.buffer.data();
            (y[0], u[0], v[0])
        };
        let blue_first = planes([0, 0, 255, 255], ByteOrder::Bgrx);
        let red_first = planes([255, 0, 0, 255], ByteOrder::Rgbx);
        assert_eq!(blue_first, red_first);
        // Red: dark luma, chroma well over the middle in V, under it in U.
        let (y, u, v) = red_first;
        assert!(y < 100 && u < 128 && v > 200, "{red_first:?}");
    }
}
