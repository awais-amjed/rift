//! A Core Video pixel buffer held by Rust, on the Mac: a picture VideoToolbox
//! decoded for a watched share, or AVFoundation for a chat video. The runner
//! hands it to Flutter where it lies, on the GPU ([`IN_PIXEL_BUFFER`]), so it
//! is never copied. It holds one reference of its own, let go with it.
use super::frames::{Picture, WatchPlanes, IN_PIXEL_BUFFER};
use std::ffi::c_void;
use std::ptr::NonNull;

#[link(name = "CoreVideo", kind = "framework")]
unsafe extern "C" {
    fn CVPixelBufferRetain(buffer: *mut c_void) -> *mut c_void;
    fn CVPixelBufferRelease(buffer: *mut c_void);
    fn CVPixelBufferGetWidth(buffer: *mut c_void) -> usize;
    fn CVPixelBufferGetHeight(buffer: *mut c_void) -> usize;
}

pub(crate) struct PixelBuffer(NonNull<c_void>);

// SAFETY: Core Video counts a buffer's references safely from any thread, and
// this only reads its size; the runner reads its pixels while it is lent.
unsafe impl Send for PixelBuffer {}

impl PixelBuffer {
    /// A reference of its own to `buffer`; None for null.
    ///
    /// # Safety
    /// `buffer` is null or a live `CVPixelBufferRef`.
    pub(crate) unsafe fn retain(buffer: *mut c_void) -> Option<PixelBuffer> {
        let buffer = NonNull::new(buffer)?;
        // SAFETY: a live pixel buffer, as the caller promises.
        unsafe { CVPixelBufferRetain(buffer.as_ptr()) };
        Some(PixelBuffer(buffer))
    }

    /// Takes over the reference the caller holds, as a `…copy…` call hands
    /// one out; None for null.
    ///
    /// # Safety
    /// `buffer` is null or a live `CVPixelBufferRef` whose reference is the
    /// caller's to give.
    pub(crate) unsafe fn adopt(buffer: *mut c_void) -> Option<PixelBuffer> {
        NonNull::new(buffer).map(PixelBuffer)
    }

    /// Its width and height, in pixels.
    pub(crate) fn size(&self) -> (u32, u32) {
        // SAFETY: held, so alive.
        unsafe {
            (
                CVPixelBufferGetWidth(self.0.as_ptr()) as u32,
                CVPixelBufferGetHeight(self.0.as_ptr()) as u32,
            )
        }
    }
}

impl Drop for PixelBuffer {
    fn drop(&mut self) {
        // SAFETY: the one reference this holds.
        unsafe { CVPixelBufferRelease(self.0.as_ptr()) };
    }
}

impl Picture for PixelBuffer {
    fn planes(&self) -> WatchPlanes {
        let (width, height) = self.size();
        WatchPlanes {
            kind: IN_PIXEL_BUFFER,
            picture: self.0.as_ptr() as *const c_void,
            ..WatchPlanes::sized(width, height)
        }
    }
}
