//! macOS: telling Dart when an audio device comes or goes, or a default
//! moves, from CoreAudio's own notifications (`coreaudio::changes`).

use crate::coreaudio;
use crate::frb_generated::StreamSink;
use std::thread;
use std::time::Duration;

/// How long CoreAudio has to go quiet before one change is reported. A
/// headset plugged in is an input, an output and two new defaults within a
/// few milliseconds.
const SETTLE: Duration = Duration::from_millis(250);

/// Watches until Dart stops listening, which is noticed at the next change
/// after it.
pub(crate) fn start(sink: StreamSink<()>) {
    thread::spawn(move || {
        let changes = match coreaudio::changes() {
            Ok(changes) => changes,
            Err(e) => {
                let _ = sink.add_error(format!("could not watch the devices: {e}"));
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
