//! Where a Mac copy of Rift may replace itself.
//!
//! macOS opens an app that was downloaded and never moved from a read-only
//! copy of its own (App Translocation), at a new random path each launch.
//! Velopack would find that copy, download an update into it and fail to put
//! it in place, every time. Moved anywhere by Finder, Applications above all,
//! the app runs from where it is and can replace itself.
//!
//! Nor can a copy on another drive than the person's home folder. Velopack
//! unpacks an update in `~/Library/Caches/velopack` and moves it over the app
//! with a rename, and a rename cannot cross drives: the update failed with
//! "Cross-device link" and the old version opened again (seen Dec 2 2026,
//! Rift on an external SSD).

use std::os::unix::fs::MetadataExt;
use std::path::Path;

/// Whether `exe` runs from App Translocation's read-only copy.
pub(crate) fn translocated(exe: &Path) -> bool {
    exe.components()
        .any(|part| part.as_os_str() == "AppTranslocation")
}

/// Whether `exe` sits on another drive than `cache`, where Velopack unpacks
/// an update before moving it in. Either one unreadable counts as the same
/// drive: the update then fails as it would have, and says so.
pub(crate) fn on_another_drive(exe: &Path, cache: &Path) -> bool {
    match (std::fs::metadata(exe), std::fs::metadata(cache)) {
        (Ok(app), Ok(cache)) => app.dev() != cache.dev(),
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_same_drive_is_not_another() {
        let dir = std::env::temp_dir();
        assert!(!on_another_drive(&dir, &dir));
    }

    #[test]
    fn another_file_system_is_another_drive() {
        // /dev is a file system of its own on Linux and macOS alike.
        assert!(on_another_drive(Path::new("/dev"), &std::env::temp_dir()));
    }

    #[test]
    fn an_unreadable_path_is_not_another_drive() {
        assert!(!on_another_drive(
            Path::new("/no/such/Rift.app"),
            &std::env::temp_dir()
        ));
    }

    #[test]
    fn a_translocated_copy_is_recognised() {
        assert!(translocated(Path::new(
            "/private/var/folders/x1/abc/T/AppTranslocation/0A1B2C3D-4E5F-6789-ABCD-EF0123456789/d/Rift.app/Contents/MacOS/RiftChat"
        )));
    }

    #[test]
    fn a_moved_copy_is_not() {
        assert!(!translocated(Path::new(
            "/Applications/Rift.app/Contents/MacOS/RiftChat"
        )));
        assert!(!translocated(Path::new(
            "/Users/someone/Downloads/Rift.app/Contents/MacOS/RiftChat"
        )));
    }

    #[test]
    fn only_a_whole_folder_name_counts() {
        assert!(!translocated(Path::new(
            "/Users/someone/AppTranslocation-notes/Rift.app/Contents/MacOS/RiftChat"
        )));
    }
}
