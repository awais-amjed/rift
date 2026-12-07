//! Hearing the Mac's devices come and go and its defaults move.
//!
//! One set of listeners on the system object serves the whole process: they
//! are put on the first time anyone asks and stay for good, and each change
//! goes to every receiver still held. A listener left on needs nothing freed,
//! so nothing can call back into freed memory.

use super::devices::global;
use super::sys::*;
use super::unit::check;
use std::ffi::c_void;
use std::ptr;
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::Mutex;

/// What changed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Change {
    /// A device was added or removed.
    Devices,
    DefaultInput,
    DefaultOutput,
}

static RECEIVERS: Mutex<Vec<Sender<Change>>> = Mutex::new(Vec::new());
/// Which of the listeners are on, so a failure is tried again by the next
/// [`changes`] without a second copy of those that went on.
static LISTENING: Mutex<[bool; 3]> = Mutex::new([false; 3]);

/// Every change from now on, until the receiver is dropped. Changes come in
/// bursts (a headset is an input, an output and two new defaults within
/// milliseconds), so a watcher settles before acting.
pub(crate) fn changes() -> Result<Receiver<Change>, String> {
    listen(&mut LISTENING.lock().unwrap_or_else(|e| e.into_inner()))?;
    let (sender, receiver) = channel();
    RECEIVERS
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .push(sender);
    Ok(receiver)
}

fn listen(on: &mut [bool; 3]) -> Result<(), String> {
    if on.iter().all(|&on| on) {
        return Ok(());
    }
    // The HAL's own thread for notifications, as WebRTC's module asks for;
    // without it the HAL sends them through the main run loop.
    let run_loop: *const c_void = ptr::null();
    // SAFETY: the address of a pointer-sized null, as the property takes.
    let status = unsafe {
        AudioObjectSetPropertyData(
            kAudioObjectSystemObject,
            &global(kAudioHardwarePropertyRunLoop),
            0,
            ptr::null(),
            std::mem::size_of::<*const c_void>() as u32,
            (&run_loop as *const *const c_void).cast(),
        )
    };
    if let Err(e) = check("asking for notifications on the HAL's thread", status) {
        log::warn!("coreaudio: {e}");
    }
    for (selector, on) in [
        kAudioHardwarePropertyDevices,
        kAudioHardwarePropertyDefaultInputDevice,
        kAudioHardwarePropertyDefaultOutputDevice,
    ]
    .into_iter()
    .zip(on.iter_mut())
    {
        if *on {
            continue;
        }
        // SAFETY: a listener that lives as long as the process, with no
        // client data to outlive.
        let status = unsafe {
            AudioObjectAddPropertyListener(
                kAudioObjectSystemObject,
                &global(selector),
                on_change,
                ptr::null_mut(),
            )
        };
        check("listening for device changes", status)?;
        *on = true;
    }
    Ok(())
}

/// On the HAL's notification thread, not a real-time one.
#[allow(non_upper_case_globals)]
unsafe extern "C" fn on_change(
    _object: AudioObjectID,
    count: u32,
    addresses: *const AudioObjectPropertyAddress,
    _data: *mut c_void,
) -> OSStatus {
    if addresses.is_null() {
        return 0;
    }
    // SAFETY: CoreAudio's `count` addresses.
    let addresses = unsafe { std::slice::from_raw_parts(addresses, count as usize) };
    let mut receivers = RECEIVERS.lock().unwrap_or_else(|e| e.into_inner());
    for address in addresses {
        let change = match address.mSelector {
            kAudioHardwarePropertyDevices => Change::Devices,
            kAudioHardwarePropertyDefaultInputDevice => Change::DefaultInput,
            kAudioHardwarePropertyDefaultOutputDevice => Change::DefaultOutput,
            _ => continue,
        };
        receivers.retain(|receiver| receiver.send(change).is_ok());
    }
    0
}
