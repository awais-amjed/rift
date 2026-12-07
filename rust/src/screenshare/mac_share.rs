//! The Mac's share encoder and capture in C and Objective-C
//! (`native/mac_share/mac_share.h`), as Rust calls them, and a picture the
//! capture hands over, held. `build.rs` builds the library into this crate.
use super::resolution::Size;
use std::ffi::{c_char, c_void, CStr};
use std::ptr::NonNull;
use std::sync::Once;

#[repr(C)]
pub(crate) struct RiftVtEncoder {
    _opaque: [u8; 0],
}

#[repr(C)]
pub(crate) struct RiftSckPicked {
    _opaque: [u8; 0],
}

#[repr(C)]
pub(crate) struct RiftSckStream {
    _opaque: [u8; 0],
}

/// `RIFT_VT_MOST_SETS`.
pub(crate) const MOST_SETS: usize = 4;

/// `RIFT_VT_NOTHING_KEPT`.
pub(crate) const NOTHING_KEPT: i32 = 1;

#[repr(C)]
pub(crate) struct RiftVtPacket {
    pub data: *const u8,
    pub len: usize,
    pub length_size: i32,
    pub sets: [*const u8; MOST_SETS],
    pub set_lens: [usize; MOST_SETS],
    pub set_count: usize,
    pub timestamp_us: i64,
    pub keyframe: i32,
}

pub(crate) type VtOutput = extern "C" fn(*mut c_void, i32, *const RiftVtPacket, i32);
pub(crate) type PickDone = extern "C" fn(*mut c_void, *mut RiftSckPicked, *const c_char);
pub(crate) type SckFrame = extern "C" fn(*mut c_void, *mut c_void);
pub(crate) type SckStopped = extern "C" fn(*mut c_void, *const c_char);

extern "C" {
    fn rift_mac_share_set_log(log: Option<extern "C" fn(i32, *const c_char)>);

    pub(crate) fn rift_vt_open(
        config: *const crate::screenshare::encoder::vt_stream::VtConfig,
        output: VtOutput,
        ctx: *mut c_void,
        error: *mut c_char,
        error_len: usize,
    ) -> *mut RiftVtEncoder;
    pub(crate) fn rift_vt_low_latency(encoder: *const RiftVtEncoder) -> i32;
    pub(crate) fn rift_vt_holds_nothing(encoder: *const RiftVtEncoder) -> i32;
    pub(crate) fn rift_vt_set_rate(
        encoder: *mut RiftVtEncoder,
        average_bps: i64,
        limit_bytes: i64,
        limit_seconds: f64,
    ) -> i32;
    pub(crate) fn rift_vt_send_nv12(
        encoder: *mut RiftVtEncoder,
        nv12: *const u8,
        timestamp_us: i64,
        keyframe: i32,
    ) -> i32;
    pub(crate) fn rift_vt_send_surface(
        encoder: *mut RiftVtEncoder,
        pixel_buffer: *mut c_void,
        timestamp_us: i64,
        keyframe: i32,
    ) -> i32;
    pub(crate) fn rift_vt_repeat(
        encoder: *mut RiftVtEncoder,
        timestamp_us: i64,
        keyframe: i32,
    ) -> i32;
    pub(crate) fn rift_vt_close(encoder: *mut RiftVtEncoder);

    pub(crate) fn rift_sck_pick(windows: i32, done: PickDone, ctx: *mut c_void) -> i32;
    pub(crate) fn rift_sck_pick_end();
    pub(crate) fn rift_sck_picked_size(
        picked: *const RiftSckPicked,
        width: *mut u32,
        height: *mut u32,
    );
    pub(crate) fn rift_sck_picked_free(picked: *mut RiftSckPicked);
    pub(crate) fn rift_sck_start(
        picked: *const RiftSckPicked,
        max_fps: i32,
        cursor: i32,
        frame: SckFrame,
        stopped: SckStopped,
        ctx: *mut c_void,
        error: *mut c_char,
        error_len: usize,
    ) -> *mut RiftSckStream;
    pub(crate) fn rift_sck_set_fps(stream: *mut RiftSckStream, max_fps: i32);
    pub(crate) fn rift_sck_stop(stream: *mut RiftSckStream);

    fn rift_cv_retain(pixel_buffer: *mut c_void) -> *mut c_void;
    fn rift_cv_release(pixel_buffer: *mut c_void);
    fn rift_cv_size(pixel_buffer: *mut c_void, width: *mut u32, height: *mut u32);
    fn rift_cv_lock(pixel_buffer: *mut c_void, stride: *mut u32) -> *const u8;
    fn rift_cv_unlock(pixel_buffer: *mut c_void);
}

/// The library's log lines, into the app's log, from the first use on.
pub(crate) fn hear_log() {
    static ONCE: Once = Once::new();
    // SAFETY: the function outlives every call; the library only stores it.
    ONCE.call_once(|| unsafe { rift_mac_share_set_log(Some(log_line)) });
}

extern "C" fn log_line(warning: i32, line: *const c_char) {
    if line.is_null() {
        return;
    }
    // SAFETY: a NUL-terminated line, alive for this call.
    let line = unsafe { CStr::from_ptr(line) }.to_string_lossy();
    if warning != 0 {
        log::warn!("mac share: {line}");
    } else {
        log::info!("mac share: {line}");
    }
}

/// The reason the library wrote into `error`, or `fallback` for none.
pub(crate) fn reason(error: &[c_char], fallback: &str) -> String {
    // SAFETY: the library writes a NUL-terminated string within the buffer;
    // one it never wrote to is all zeros, the empty string.
    let reason = unsafe { CStr::from_ptr(error.as_ptr()) }.to_string_lossy();
    if reason.is_empty() {
        fallback.to_string()
    } else {
        reason.into_owned()
    }
}

/// A picture from ScreenCaptureKit, held: a `CVPixelBufferRef` in BGRA on an
/// IOSurface. Encoding reads it on the GPU; a raw feed reads it from memory.
/// It goes back to the stream once the last holder lets go.
pub(crate) struct SckPicture {
    raw: NonNull<c_void>,
    size: Size,
}

// SAFETY: a CVPixelBuffer is retained, released and read from any thread;
// nothing here writes to it.
unsafe impl Send for SckPicture {}
unsafe impl Sync for SckPicture {}

impl SckPicture {
    /// Holds the picture the stream lent for its call.
    ///
    /// # Safety
    /// `pixel_buffer` must be a live `CVPixelBufferRef`.
    pub(crate) unsafe fn hold(pixel_buffer: *mut c_void) -> Option<SckPicture> {
        let raw = NonNull::new(rift_cv_retain(pixel_buffer))?;
        let (mut width, mut height) = (0, 0);
        rift_cv_size(raw.as_ptr(), &mut width, &mut height);
        Some(SckPicture {
            raw,
            size: Size { width, height },
        })
    }

    pub(crate) fn raw(&self) -> *mut c_void {
        self.raw.as_ptr()
    }

    pub(crate) fn size(&self) -> Size {
        self.size
    }

    /// Reads the picture from memory: rows of four bytes a pixel, blue first,
    /// `stride` apart. None if it cannot be locked.
    pub(crate) fn read<R>(&self, with: impl FnOnce(&[u8], u32) -> R) -> Option<R> {
        let mut stride = 0;
        // SAFETY: the buffer is held; the lock is read-only and undone below.
        let base = unsafe { rift_cv_lock(self.raw(), &mut stride) };
        if base.is_null() {
            return None;
        }
        let len = stride as usize * self.size.height as usize;
        // SAFETY: locked, the buffer holds `height` rows of `stride` bytes.
        let read = with(unsafe { std::slice::from_raw_parts(base, len) }, stride);
        // SAFETY: locked above.
        unsafe { rift_cv_unlock(self.raw()) };
        Some(read)
    }
}

impl Drop for SckPicture {
    fn drop(&mut self) {
        // SAFETY: held since `hold`, let go once.
        unsafe { rift_cv_release(self.raw()) };
    }
}
