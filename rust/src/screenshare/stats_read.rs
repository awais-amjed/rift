//! A WebRTC stats read that failed, said once in the log.
//!
//! LiveKit's Rust SDK used to abort Rift on a stats report it could not parse
//! (a decimal comma on Linux, `CALLS.md` *The number format on Linux*). The
//! fork now returns an error instead (`RIFT.md`), and every read here treats
//! an error as no reading. On its own that is silent: a share would go on
//! with no send report, no first-frame probe, and its watchers sending no
//! receive reports, and the log would not say why. So the first failure is
//! logged, once, since every read after it fails the same way.

use std::fmt::Display;
use std::sync::atomic::{AtomicBool, Ordering};

/// Whether a failed read has been logged yet.
static LOGGED: AtomicBool = AtomicBool::new(false);

/// The reports, or None when WebRTC's could not be read.
pub(crate) fn reports<T, E: Display>(read: Result<T, E>) -> Option<T> {
    match read {
        Ok(reports) => Some(reports),
        Err(error) => {
            if first_failure(&LOGGED) {
                log::warn!("stats: WebRTC's report could not be read, so none is made: {error}");
            }
            None
        }
    }
}

/// True the first time it is asked about [said], false after.
fn first_failure(said: &AtomicBool) -> bool {
    !said.swap(true, Ordering::Relaxed)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_read_that_worked_is_kept() {
        assert_eq!(reports::<_, String>(Ok(vec![1, 2])), Some(vec![1, 2]));
    }

    #[test]
    fn a_read_that_failed_is_no_reading() {
        assert_eq!(reports::<Vec<u8>, _>(Err("malformed stats report")), None);
    }

    #[test]
    fn only_the_first_failure_is_said() {
        let said = AtomicBool::new(false);
        assert!(first_failure(&said));
        assert!(!first_failure(&said));
        assert!(!first_failure(&said));
    }
}
