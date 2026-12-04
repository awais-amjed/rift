//! macOS: an autorelease pool around Objective-C reached from a Rust thread.
//!
//! Objective-C hands back most objects "autoreleased": freed when the
//! thread's current pool is drained. A Rust thread has none of its own, and
//! the one the runtime makes for it is drained only when the thread ends,
//! which a watch's never does. So each decoded picture's wrapper, asked for
//! its pixel buffer through libwebrtc, stayed alive, and the picture's
//! IOSurface with it: after about 16,000 pictures (six minutes at 45 a
//! second) macOS made no more, and the picture froze while its data still
//! came (Dec 4 2026).
use std::ffi::c_void;

#[link(name = "objc")]
unsafe extern "C" {
    fn objc_autoreleasePoolPush() -> *mut c_void;
    fn objc_autoreleasePoolPop(pool: *mut c_void);
}

/// Runs `work` inside a pool of its own, drained as it returns, or unwinds.
pub(crate) fn pooled<T>(work: impl FnOnce() -> T) -> T {
    struct Pool(*mut c_void);
    impl Drop for Pool {
        fn drop(&mut self) {
            // SAFETY: the pool pushed below, popped once, on its thread.
            unsafe { objc_autoreleasePoolPop(self.0) };
        }
    }
    // SAFETY: pushing a pool has no preconditions.
    let _pool = Pool(unsafe { objc_autoreleasePoolPush() });
    work()
}
