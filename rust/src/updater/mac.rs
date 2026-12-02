//! Where a Mac copy of Rift may replace itself.
//!
//! macOS opens an app that was downloaded and never moved from a read-only
//! copy of its own (App Translocation), at a new random path each launch.
//! Velopack would find that copy, download an update into it and fail to put
//! it in place, every time. Moved anywhere by Finder, Applications above all,
//! the app runs from where it is and can replace itself.

use std::path::Path;

/// Whether `exe` runs from App Translocation's read-only copy.
pub(crate) fn translocated(exe: &Path) -> bool {
    exe.components()
        .any(|part| part.as_os_str() == "AppTranslocation")
}

#[cfg(test)]
mod tests {
    use super::*;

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
