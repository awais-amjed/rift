//! Rift updating itself (see `crate::updater`). Windows, Linux and macOS
//! only; elsewhere every call reports that there is nothing to update.

use crate::frb_generated::StreamSink;

/// A release newer than the one installed.
pub struct AvailableUpdate {
    pub version: String,
    /// The release notes, as written in the tag's message.
    pub notes_markdown: String,
    /// What the download weighs: the changes since this version when the
    /// release carries them, otherwise the whole package.
    pub download_bytes: u32,
}

/// How far a download is.
pub struct UpdateDownloadProgress {
    pub downloaded_bytes: u32,
    /// What it weighs in all. It changes once, when a delta fails to apply
    /// and the full package is fetched instead, and the count starts again.
    pub total_bytes: u32,
    /// Over the last few seconds; 0 while paused, and for the first second.
    pub bytes_per_second: u32,
}

/// Run once at start, as early as possible. May apply an update downloaded
/// before and restart into it, in which case it does not return. Returns the
/// installed version, or `None` when this copy cannot update itself — it was
/// not installed by Rift's installer, AppImage or Mac package.
pub fn updater_startup() -> Option<String> {
    #[cfg(desktop)]
    {
        crate::updater::startup()
    }
    #[cfg(not(desktop))]
    {
        None
    }
}

/// Looks for a newer release; pre-releases count when `include_prereleases`.
pub fn updater_check(include_prereleases: bool) -> Result<Option<AvailableUpdate>, String> {
    #[cfg(desktop)]
    {
        crate::updater::check(include_prereleases)
    }
    #[cfg(not(desktop))]
    {
        let _ = include_prereleases;
        Ok(None)
    }
}

/// Downloads what [updater_check] last found. The stream says how far it is
/// several times a second, and ends once the update is ready, or with an
/// error — also when [updater_cancel] ended it.
pub fn updater_download(sink: StreamSink<UpdateDownloadProgress>) {
    #[cfg(desktop)]
    {
        crate::updater::download(sink);
    }
    #[cfg(not(desktop))]
    {
        let _ = sink.add_error("Rift updates itself only on Windows, Linux and macOS".to_string());
    }
}

/// Holds the download where it is, letting the connection go.
pub fn updater_pause() {
    #[cfg(desktop)]
    crate::updater::pause();
}

/// Carries a paused download on from where it stopped.
pub fn updater_resume() {
    #[cfg(desktop)]
    crate::updater::resume();
}

/// Ends the download and throws away what it brought.
pub fn updater_cancel() {
    #[cfg(desktop)]
    crate::updater::cancel();
}

/// Throws away a downloaded update waiting for a restart, so the next start
/// does not put it in place.
pub fn updater_discard_pending() -> Result<(), String> {
    #[cfg(desktop)]
    {
        crate::updater::discard_pending()
    }
    #[cfg(not(desktop))]
    {
        Ok(())
    }
}

/// The version already downloaded and waiting for a restart, if any.
pub fn updater_pending_version() -> Option<String> {
    #[cfg(desktop)]
    {
        crate::updater::pending_version()
    }
    #[cfg(not(desktop))]
    {
        None
    }
}

/// Sets the downloaded update to be put in place once this process exits;
/// Rift then starts again by itself. Quit straight after this succeeds.
pub fn updater_apply_on_exit() -> Result<(), String> {
    #[cfg(desktop)]
    {
        crate::updater::apply_on_exit()
    }
    #[cfg(not(desktop))]
    {
        Err("Rift updates itself only on Windows, Linux and macOS".to_string())
    }
}
