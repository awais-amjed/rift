//! Whether Rift may record the microphone, as macOS's privacy settings have
//! it. A process that may not still opens the device and is handed silence,
//! so it has to be asked first to say why.

use std::ffi::{c_char, c_void, CStr};

/// What macOS says about the microphone.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Microphone {
    /// Not asked yet: opening the device brings up macOS's own prompt, and
    /// it records silence until that is answered.
    NotAsked,
    /// Turned off in System Settings, or by a profile.
    Refused,
    Allowed,
}

#[link(name = "objc")]
extern "C" {
    fn objc_getClass(name: *const c_char) -> *mut c_void;
    fn sel_registerName(name: *const c_char) -> *mut c_void;
    fn objc_msgSend();
}

#[link(name = "AVFoundation", kind = "framework")]
extern "C" {
    static AVMediaTypeAudio: *const c_void;
}

const CLASS: &CStr = c"AVCaptureDevice";
const SELECTOR: &CStr = c"authorizationStatusForMediaType:";

/// `+[AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio]`.
pub(crate) fn microphone() -> Microphone {
    // SAFETY: Objective-C's runtime, called with the method's own signature
    // (a class, a selector and an NSString, answering an NSInteger), as
    // `objc_msgSend` must be on arm64.
    let status = unsafe {
        let class = objc_getClass(CLASS.as_ptr());
        if class.is_null() {
            return Microphone::NotAsked;
        }
        let selector = sel_registerName(SELECTOR.as_ptr());
        let send: unsafe extern "C" fn(*mut c_void, *mut c_void, *const c_void) -> isize =
            std::mem::transmute(objc_msgSend as unsafe extern "C" fn());
        send(class, selector, AVMediaTypeAudio)
    };
    // AVAuthorizationStatus: NotDetermined 0, Restricted 1, Denied 2,
    // Authorized 3.
    match status {
        3 => Microphone::Allowed,
        1 | 2 => Microphone::Refused,
        _ => Microphone::NotAsked,
    }
}
