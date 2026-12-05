//! macOS: an autorelease pool around Objective-C reached from a Rust thread.
//!
//! Objective-C hands back most objects "autoreleased": freed when the
//! thread's current pool is drained. A Rust thread has none of its own, and
//! the one the runtime makes for it is drained only when the thread ends,
//! which a long-lived thread's never does. A watch's decoded pictures were
//! kept that way, IOSurface and all, until macOS made no more and the
//! picture froze (Dec 4 2026); LiveKit's fork now drains those itself.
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
