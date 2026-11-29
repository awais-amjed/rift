//! Windows: telling Dart when an audio device comes or goes, or the default
//! changes, from Windows' own endpoint notifications.

use crate::frb_generated::StreamSink;
use std::sync::mpsc::{self, Sender};
use std::thread;
use std::time::Duration;
use wasapi::{DeviceEnumerator, DeviceEventCallbacks};

/// How long Windows has to go quiet before one change is reported. A new
/// default arrives once for each of its three roles, and a headset plugged in
/// is a device added and its state changing besides.
const SETTLE: Duration = Duration::from_millis(250);

/// Watches until Dart stops listening, which is noticed at the next change
/// after it: the notifications are unregistered with the thread's end.
pub(crate) fn start(sink: StreamSink<()>) {
    thread::spawn(move || {
        // See `audio_endpoints::list` on why the result is not checked.
        let _ = wasapi::initialize_mta().ok();
        let (changed, changes) = mpsc::channel();
        let enumerator = match DeviceEnumerator::new() {
            Ok(enumerator) => enumerator,
            Err(e) => {
                let _ = sink.add_error(format!("no device enumerator: {e:?}"));
                return;
            }
        };
        // Held for as long as the watch runs: dropping it unregisters.
        let _registration = match enumerator.register_notification_callback(callbacks(&changed)) {
            Ok(registration) => registration,
            Err(e) => {
                let _ = sink.add_error(format!("could not watch the devices: {e:?}"));
                return;
            }
        };
        while changes.recv().is_ok() {
            while changes.recv_timeout(SETTLE).is_ok() {}
            if sink.add(()).is_err() {
                return;
            }
        }
    });
}

/// Every notification that changes what the pickers list or what "System
/// default" means. A property change is left out: Windows sends one for
/// every volume step, and none of them adds or removes anything.
fn callbacks(changed: &Sender<()>) -> DeviceEventCallbacks {
    let mut callbacks = DeviceEventCallbacks::new();
    let tell = changed.clone();
    callbacks.set_default_device_callback(move |_, _, _| {
        let _ = tell.send(());
    });
    let tell = changed.clone();
    callbacks.set_device_added_callback(move |_| {
        let _ = tell.send(());
    });
    let tell = changed.clone();
    callbacks.set_device_removed_callback(move |_| {
        let _ = tell.send(());
    });
    let tell = changed.clone();
    callbacks.set_device_state_callback(move |_, _| {
        let _ = tell.send(());
    });
    callbacks
}
