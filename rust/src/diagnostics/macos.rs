//! macOS: the GPUs, as Metal lists them. Apple Silicon has one, on the same
//! chip, so its name is the chip's (`Apple M2`); the working set says how
//! much of the shared memory Metal will let one app hold.
//!
//! Metal is Objective-C, reached here through the runtime's own C functions
//! rather than a binding crate: four messages, once per run.
use std::ffi::{c_char, c_void, CStr};

type Id = *mut c_void;
type Sel = *mut c_void;

#[link(name = "Metal", kind = "framework")]
extern "C" {
    /// Every GPU, as an `NSArray` the caller owns.
    fn MTLCopyAllDevices() -> Id;
}

#[link(name = "objc")]
extern "C" {
    fn objc_msgSend();
    fn sel_registerName(name: *const c_char) -> Sel;
    fn objc_release(object: Id);
    fn objc_autoreleasePoolPush() -> *mut c_void;
    fn objc_autoreleasePoolPop(pool: *mut c_void);
}

pub(super) fn log() {
    // SAFETY: each message is sent with the signature Metal and Foundation
    // declare for it, to an object Metal handed over.
    unsafe {
        let pool = objc_autoreleasePoolPush();
        let devices = MTLCopyAllDevices();
        if devices.is_null() {
            log::info!("gpu: Metal lists none");
        } else {
            let count: unsafe extern "C" fn(Id, Sel) -> usize = msg();
            let at: unsafe extern "C" fn(Id, Sel, usize) -> Id = msg();
            let n = count(devices, sel(c"count"));
            for i in 0..n {
                let device = at(devices, sel(c"objectAtIndex:"), i);
                if !device.is_null() {
                    log::info!("{}", describe(device));
                }
            }
            objc_release(devices);
        }
        objc_autoreleasePoolPop(pool);
    }
}

/// # Safety
/// `device` is an `id<MTLDevice>`.
unsafe fn describe(device: Id) -> String {
    let object: unsafe extern "C" fn(Id, Sel) -> Id = msg();
    let text: unsafe extern "C" fn(Id, Sel) -> *const c_char = msg();
    let flag: unsafe extern "C" fn(Id, Sel) -> bool = msg();
    let number: unsafe extern "C" fn(Id, Sel) -> u64 = msg();
    let name = object(device, sel(c"name"));
    let name = if name.is_null() {
        String::new()
    } else {
        let utf8 = text(name, sel(c"UTF8String"));
        if utf8.is_null() {
            String::new()
        } else {
            CStr::from_ptr(utf8).to_string_lossy().into_owned()
        }
    };
    super::metal_gpu_line(
        &name,
        flag(device, sel(c"hasUnifiedMemory")),
        number(device, sel(c"recommendedMaxWorkingSetSize")),
    )
}

/// `objc_msgSend` as the function it is for one message: on Apple Silicon it
/// must be called through a pointer of the exact signature.
///
/// # Safety
/// `F` is an `extern "C"` function pointer type.
unsafe fn msg<F: Copy>() -> F {
    let send: unsafe extern "C" fn() = objc_msgSend;
    std::mem::transmute_copy(&send)
}

unsafe fn sel(name: &CStr) -> Sel {
    sel_registerName(name.as_ptr())
}
