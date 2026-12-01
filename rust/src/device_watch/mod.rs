//! Telling Dart when an audio device comes or goes, or the default changes,
//! where WebRTC does not (`api::audio_endpoints::audio_device_changes`).

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "macos")]
mod macos;
#[cfg(target_os = "windows")]
mod windows;

#[cfg(target_os = "linux")]
pub(crate) use linux::start;
#[cfg(target_os = "macos")]
pub(crate) use macos::start;
#[cfg(target_os = "windows")]
pub(crate) use windows::start;
