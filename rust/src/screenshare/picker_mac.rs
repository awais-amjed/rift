//! Apple's share picker, heard beside libwebrtc's ScreenCaptureKit capturer.
//!
//! On a Mac every capture is picked in Apple's picker, which the capturer puts
//! up as it starts (`HostPlatform.picksShareSourceInApp`). So the first
//! picture waits on a person, as under Wayland, and the share says so
//! ([`Progress::Picking`]) rather than give up after the first picture's
//! usual 10 s; the picker's answer starts that clock ([`Progress::Picked`]).
//! And the capture's end before a first picture is told by what the picker
//! answered (`picker::why_no_picture`): closed without a choice is no
//! failure, and a picker that could not open is.
//!
//! The listening is Objective-C (`picker_mac.m`, compiled by build.rs). Not
//! yet driven on a Mac.
use super::capture::Progress;
use super::picker::{self, PickerAnswer};
use std::ffi::{c_char, c_void, CStr};
use std::sync::{Arc, Condvar, Mutex};
use std::time::Duration;
use tokio::sync::mpsc::UnboundedSender;

/// How long a capture that failed before its first picture waits for the
/// picker's answer. libwebrtc learns of a cancel from the same picker, and
/// its capture can fail on the next tick, a moment before this hears it.
const ANSWER_WAIT: Duration = Duration::from_millis(250);

// `picker_mac.m`'s numbers for an answer.
const PICKED: i32 = 0;
const CANCELLED: i32 = 1;
const FAILED: i32 = 2;

type Answered = extern "C" fn(context: *const c_void, answer: i32, why: *const c_char);

extern "C" {
    fn rift_picker_watch_start(context: *const c_void, answered: Answered) -> *mut c_void;
    fn rift_picker_watch_stop(handle: *mut c_void);
}

/// A capture's watch on the picker, from just before it starts until it ends.
pub(crate) struct PickerWatch {
    handle: *mut c_void,
    /// One strong count lent to `picker_mac.m` as its context, taken back
    /// once it can no longer call [`answered`].
    lent: *const Heard,
    heard: Arc<Heard>,
}

// SAFETY: the handle is only passed back to `rift_picker_watch_stop`, which
// may be called from any thread, and `lent` is a count of `heard`, which is
// Send and Sync.
unsafe impl Send for PickerWatch {}
unsafe impl Sync for PickerWatch {}

struct Heard {
    first: Mutex<Option<PickerAnswer>>,
    came: Condvar,
    /// The capture's start, told when something is picked.
    progress: UnboundedSender<Progress>,
}

impl PickerWatch {
    /// Listens to the picker, and tells `progress` the first picture now
    /// waits on a person. Called before the capturer starts, which is when
    /// the picker comes up, so no answer goes unheard.
    pub(crate) fn start(progress: &UnboundedSender<Progress>) -> Arc<PickerWatch> {
        let heard = Arc::new(Heard {
            first: Mutex::new(None),
            came: Condvar::new(),
            progress: progress.clone(),
        });
        let lent = Arc::into_raw(heard.clone());
        // SAFETY: `lent` stays valid until `rift_picker_watch_stop` returns
        // (Drop), after which the watch never calls `answered` again.
        let handle = unsafe { rift_picker_watch_start(lent.cast(), answered) };
        if handle.is_null() {
            log::warn!("capture: could not listen to Apple's share picker");
        }
        let _ = progress.send(Progress::Picking);
        Arc::new(PickerWatch {
            handle,
            lent,
            heard,
        })
    }

    /// Why the capture ended before its first picture, from the picker's
    /// answer, waited for a moment if it has not come yet.
    pub(crate) fn why_no_picture(&self) -> String {
        let first = self.heard.first.lock().unwrap_or_else(|e| e.into_inner());
        let (first, _) = self
            .heard
            .came
            .wait_timeout_while(first, ANSWER_WAIT, |first| first.is_none())
            .unwrap_or_else(|e| e.into_inner());
        picker::why_no_picture(first.as_ref())
    }
}

impl Drop for PickerWatch {
    fn drop(&mut self) {
        // SAFETY: the handle `rift_picker_watch_start` gave, stopped once.
        unsafe { rift_picker_watch_stop(self.handle) };
        // SAFETY: the count lent in `start`, which nothing uses any more.
        drop(unsafe { Arc::from_raw(self.lent) });
    }
}

/// The picker's answer, on whatever thread it gives it.
extern "C" fn answered(context: *const c_void, answer: i32, why: *const c_char) {
    // SAFETY: the context `start` lent, still held (see Drop).
    let heard = unsafe { &*context.cast::<Heard>() };
    let answer = match answer {
        PICKED => PickerAnswer::Picked,
        CANCELLED => PickerAnswer::Cancelled,
        FAILED => PickerAnswer::Failed(if why.is_null() {
            String::new()
        } else {
            // SAFETY: a C string the call lends for its length.
            unsafe { CStr::from_ptr(why) }
                .to_string_lossy()
                .into_owned()
        }),
        _ => return,
    };
    let mut first = heard.first.lock().unwrap_or_else(|e| e.into_inner());
    if !picker::note(&mut first, answer.clone()) {
        return;
    }
    match &answer {
        PickerAnswer::Picked => {
            log::info!("capture: picked in Apple's share picker");
            let _ = heard.progress.send(Progress::Picked);
        }
        PickerAnswer::Cancelled => log::info!("capture: Apple's share picker closed"),
        PickerAnswer::Failed(why) => {
            log::warn!("capture: Apple's share picker could not open: {why}")
        }
    }
    heard.came.notify_all();
}
