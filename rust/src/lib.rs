pub mod api;
#[cfg(any(target_os = "windows", target_os = "linux", target_os = "macos"))]
mod audio_endpoints;
#[cfg(target_os = "macos")]
mod autorelease;
mod blob_cipher;
mod call_clip;
#[cfg(desktop)]
mod clips;
// The Mac's devices and streams, shared by everything below that plays or
// records there; its pure parts are tested on any computer.
#[cfg(any(target_os = "macos", test))]
mod coreaudio;
#[cfg(any(target_os = "windows", target_os = "linux", target_os = "macos"))]
mod cue;
#[cfg(any(target_os = "windows", target_os = "linux", target_os = "macos"))]
mod device_watch;
mod diagnostics;
#[cfg(desktop)]
mod dpdfnet;
#[cfg(target_os = "windows")]
mod ducking;
mod frb_generated;
#[cfg(desktop)]
mod games;
mod logging;
#[cfg(any(target_os = "windows", target_os = "linux", target_os = "macos"))]
mod mic_test;
#[cfg(target_os = "linux")]
mod pulse;
mod screenshare;
mod signatures;
#[cfg(desktop)]
mod sharing;
#[cfg(target_os = "windows")]
mod toast;
#[cfg(desktop)]
mod updater;
#[cfg(desktop)]
mod watching;
