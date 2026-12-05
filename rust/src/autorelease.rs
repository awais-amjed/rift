//! macOS: an autorelease pool around Objective-C reached from a Rust thread.
//!
//! Objective-C hands back most objects "autoreleased": freed when the
//! thread's current pool is drained. A Rust thread has none of its own, and
//! the one the runtime makes for it is drained only when the thread ends,
//! which a long-lived thread's never does. A watch's decoded pictures were
//! kept that way, IOSurface and all, until macOS made no more and the
//! picture froze (Dec 4 2026); LiveKit's fork now drains those itself. A
//! share's threads, which call VideoToolbox, CoreVideo and libwebrtc's
//! ScreenCaptureKit capturer for every picture, drain one each pass.
use std::ffi::c_void;

#[link(name = "objc")]
unsafe extern "C" {
    fn objc_autoreleasePoolPush() -> *mut c_void;
    fn objc_autoreleasePoolPop(pool: *mut c_void);
}

/// A pool, drained when it goes out of scope: one pass of a long-lived
/// thread's loop holds one, whichever way the pass ends. Not `Send`: it is
/// drained on the thread that made it.
pub(crate) struct Pool(*mut c_void);

impl Drop for Pool {
    fn drop(&mut self) {
        // SAFETY: the pool `pool` pushed, popped once, on its thread, and
        // pools are popped in the reverse order they were pushed.
        unsafe { objc_autoreleasePoolPop(self.0) };
    }
}

/// A pool of this thread's own, until the one returned is dropped.
pub(crate) fn pool() -> Pool {
    // SAFETY: pushing a pool has no preconditions.
    Pool(unsafe { objc_autoreleasePoolPush() })
}

/// Runs `work` inside a pool of its own, drained as it returns, or unwinds.
pub(crate) fn pooled<T>(work: impl FnOnce() -> T) -> T {
    let _pool = pool();
    work()
}
